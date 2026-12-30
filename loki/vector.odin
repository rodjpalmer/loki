package loki

import "base:runtime"
import "core:fmt"
import "core:math"
import "core:slice"
import "core:strconv"
import "core:strings"

// ---------------------------------------------------------------------------
// loki:vector - shapes that stay sharp: paths, fills, strokes and a tree of them
// ---------------------------------------------------------------------------
//
// The tree is in vector.loki. For every picture it is written out as rows of numbers (see
// Vector_Row), which vector.draw, pick and bounds walk through in the same way. A shape
// becomes straight edges, and vector_scan finds how much of each pixel they cover: exactly
// from left to right, and on VECTOR_LINES lines from top to bottom. A stroke is turned into
// polygons that may overlap, as all of them run the same way around.
//
// Colours are premultiplied by their alpha until the picture is done.

VECTOR_MODULE :: string(#load("vector.loki"))

VECTOR_LINES :: 8  // in each pixel
VECTOR_NUMBERS :: 31 // in a row

@(private="file")
Point :: [2]f64

// x' = a*x + c*y + e, y' = b*x + d*y + f, as in SVG
@(private="file")
Matrix :: struct { a, b, c, d, e, f: f64 }

@(private="file")
IDENTITY :: Matrix{1, 0, 0, 1, 0, 0}

@(private="file")
mul :: proc(m, n: Matrix) -> Matrix { // n first
	return {
		m.a * n.a + m.c * n.b, m.b * n.a + m.d * n.b,
		m.a * n.c + m.c * n.d, m.b * n.c + m.d * n.d,
		m.a * n.e + m.c * n.f + m.e, m.b * n.e + m.d * n.f + m.f,
	}
}

@(private="file")
apply :: #force_inline proc(m: Matrix, p: Point) -> Point {
	return {m.a * p.x + m.c * p.y + m.e, m.b * p.x + m.d * p.y + m.f}
}

@(private="file")
inverse :: proc(m: Matrix) -> (Matrix, bool) {
	det := m.a * m.d - m.b * m.c
	if abs(det) < 1e-12 || math.is_nan(det) || math.is_inf(det) do return {}, false
	k := 1 / det
	return {
		m.d * k, -m.b * k, -m.c * k, m.a * k,
		(m.c * m.f - m.d * m.e) * k, (m.b * m.e - m.a * m.f) * k,
	}, true
}

// How much longer it makes things at most
@(private="file")
scale_of :: proc(m: Matrix) -> f64 {
	return max(math.hypot(m.a, m.b), math.hypot(m.c, m.d), 1e-9)
}

@(private="file")
Row_Kind :: enum { Shape, Enter, Leave }

// One row of numbers, in this order. An index is one into the lists or pictures, or -1.
@(private="file")
Row :: struct {
	kind:           Row_Kind,
	m:              Matrix, // 1..5: x, y, angle, scale_x, scale_y; 6..11: a matrix inside of that
	opacity:        f64,    // 12
	clip:           int,    // 13: a list, a path
	path:           int,    // 14: a list
	fill:           int,    // 15: 0xRRGGBB or -1
	fill_alpha:     f64,
	fill_gradient:  int,    // 17: a list
	picture:        int,    // 18: a picture, whose size is in the list of the same number as 19
	picture_size:   int,
	even_odd:       bool,   // 20
	stroke:         int,    // 21
	stroke_alpha:   f64,
	stroke_gradient: int,   // 23
	width:          f64,
	cap:            int,    // 25: butt, round, square
	join:           int,    // miter, round, bevel
	miter:          f64,
	dash:           int,    // 28: a list
	dash_offset:    f64,
	box:            bool,   // 30: for picking it is as large as the box around it
}

@(private="file")
read_row :: proc(v: Value) -> (r: Row, ok: bool) {
	n := floats(v)
	if len(n) < 1 do return
	r.kind = Row_Kind(clamp(int(n[0]), 0, 2))
	if r.kind == .Leave do return r, true
	if len(n) < VECTOR_NUMBERS do return
	for x in n do if math.is_nan(x) || math.is_inf(x) do return
	angle := math.to_radians(n[3])
	sin, cos: f64 = 0, 1
	if angle != 0 do sin, cos = math.sincos(angle)
	r.m = {cos * n[4], sin * n[4], -sin * n[5], cos * n[5], n[1], n[2]}
	inner := Matrix{n[6], n[7], n[8], n[9], n[10], n[11]}
	if inner != IDENTITY do r.m = mul(r.m, inner)
	r.opacity, r.clip, r.path = clamp(n[12], 0, 1), int(n[13]), int(n[14])
	r.fill, r.fill_alpha, r.fill_gradient = int(n[15]), clamp(n[16], 0, 1), int(n[17])
	r.picture, r.picture_size, r.even_odd = int(n[18]), int(n[19]), n[20] != 0
	r.stroke, r.stroke_alpha, r.stroke_gradient, r.width = int(n[21]), clamp(n[22], 0, 1), int(n[23]), n[24]
	r.cap, r.join, r.miter, r.dash, r.dash_offset, r.box = int(n[25]), int(n[26]), max(n[27], 1), int(n[28]), n[29], n[30] != 0
	return r, true
}

// --- from a path to lines -------------------------------------------------------------------

// What a path is made of: a number for the kind and then those behind it
@(private="file")
STEP_NUMBERS := [?]int{
	2, // 0 move: x y
	2, // 1 line: x y
	4, // 2 quad: cx cy x y
	6, // 3 curve: ax ay bx by x y
	0, // 4 close
	6, // 5 rectangle: x y w h rx ry
	4, // 6 ellipse: cx cy rx ry
	7, // 7 arc, as in SVG: rx ry angle large sweep x y
}

@(private="file")
Line :: struct { first, count: int, closed: bool }

@(private="file")
Lines :: struct { points: [dynamic]Point, lines: [dynamic]Line }

@(private="file")
new_lines :: proc() -> Lines {
	return {make([dynamic]Point, 0, 64, context.temp_allocator), make([dynamic]Line, 0, 4, context.temp_allocator)}
}

@(private="file")
box_of :: proc(l: ^Lines) -> (lo, hi: Point) {
	if len(l.points) == 0 do return
	lo, hi = l.points[0], l.points[0]
	for p in l.points {
		lo = {min(lo.x, p.x), min(lo.y, p.y)}
		hi = {max(hi.x, p.x), max(hi.y, p.y)}
	}
	return
}

// `near`: how far a line may be from the curve
@(private="file")
flatten :: proc(path: []f64, near: f64) -> Lines {
	l := new_lines()
	at, start: Point
	open := false

	begin :: proc(l: ^Lines, open: ^bool, p: Point) {
		if open^ do return
		append(&l.lines, Line{len(l.points), 1, false})
		append(&l.points, p)
		open^ = true
	}
	to :: proc(l: ^Lines, p: Point) {
		append(&l.points, p)
		l.lines[len(l.lines) - 1].count += 1
	}
	finish :: proc(l: ^Lines, open: ^bool) {
		if open^ do l.lines[len(l.lines) - 1].closed = true
		open^ = false
	}
	pieces :: proc(x: f64) -> int { return clamp(int(math.ceil(math.sqrt(x))), 1, 256) }
	round_pieces :: proc(radius, turn, near: f64) -> int {
		if radius <= near do return 4
		return clamp(int(math.ceil(abs(turn) / (2 * math.acos(1 - near / radius)))), 1, 512)
	}
	// a part of an ellipse, without the first point
	turn_to :: proc(l: ^Lines, c, r: Point, tilt, from, turn, near: f64) {
		n := round_pieces(max(r.x, r.y), turn, near)
		ts, tc := math.sincos(tilt)
		for i in 1 ..= n {
			s, co := math.sincos(from + turn * f64(i) / f64(n))
			x, y := r.x * co, r.y * s
			to(l, {c.x + x * tc - y * ts, c.y + x * ts + y * tc})
		}
	}

	for i := 0; i < len(path); {
		kind := int(path[i])
		if kind < 0 || kind >= len(STEP_NUMBERS) || i + 1 + STEP_NUMBERS[kind] > len(path) do break
		n := path[i + 1:][:STEP_NUMBERS[kind]]
		i += 1 + len(n)
		bad := false
		for x in n do if math.is_nan(x) || math.is_inf(x) do bad = true
		if bad do continue
		switch kind {
		case 0:
			open = false
			at = {n[0], n[1]}
			start = at
		case 1:
			begin(&l, &open, at)
			at = {n[0], n[1]}
			to(&l, at)
		case 2:
			begin(&l, &open, at)
			a, b := Point{n[0], n[1]}, Point{n[2], n[3]}
			d := at - 2 * a + b
			count := pieces(math.hypot(d.x, d.y) / (4 * near))
			for k in 1 ..= count {
				t := f64(k) / f64(count)
				u := 1 - t
				to(&l, u * u * at + 2 * u * t * a + t * t * b)
			}
			at = b
		case 3:
			begin(&l, &open, at)
			a, b, c := Point{n[0], n[1]}, Point{n[2], n[3]}, Point{n[4], n[5]}
			d, e := at - 2 * a + b, a - 2 * b + c
			count := pieces(0.75 * max(math.hypot(d.x, d.y), math.hypot(e.x, e.y)) / near)
			for k in 1 ..= count {
				t := f64(k) / f64(count)
				u := 1 - t
				to(&l, u * u * u * at + 3 * u * u * t * a + 3 * u * t * t * b + t * t * t * c)
			}
			at = c
		case 4:
			finish(&l, &open)
			at = start
		case 5:
			x, y, w, h := n[0], n[1], n[2], n[3]
			if w <= 0 || h <= 0 do continue
			r := Point{clamp(n[4], 0, w / 2), clamp(n[5], 0, h / 2)}
			open = false
			if r.x <= 0 || r.y <= 0 {
				begin(&l, &open, {x, y})
				to(&l, {x + w, y})
				to(&l, {x + w, y + h})
				to(&l, {x, y + h})
			} else {
				begin(&l, &open, {x + r.x, y})
				Q :: math.PI / 2
				to(&l, {x + w - r.x, y})
				turn_to(&l, {x + w - r.x, y + r.y}, r, 0, -Q, Q, near)
				to(&l, {x + w, y + h - r.y})
				turn_to(&l, {x + w - r.x, y + h - r.y}, r, 0, 0, Q, near)
				to(&l, {x + r.x, y + h})
				turn_to(&l, {x + r.x, y + h - r.y}, r, 0, Q, Q, near)
				to(&l, {x, y + r.y})
				turn_to(&l, {x + r.x, y + r.y}, r, 0, 2 * Q, Q, near)
			}
			finish(&l, &open)
			at = {x, y}
			start = at
		case 6:
			if n[2] <= 0 || n[3] <= 0 do continue
			open = false
			begin(&l, &open, {n[0] + n[2], n[1]})
			turn_to(&l, {n[0], n[1]}, {n[2], n[3]}, 0, 0, math.TAU, near)
			finish(&l, &open)
			at = {n[0] + n[2], n[1]}
			start = at
		case 7:
			begin(&l, &open, at)
			end := Point{n[5], n[6]}
			r := Point{abs(n[0]), abs(n[1])}
			if at == end do continue
			if r.x == 0 || r.y == 0 {
				to(&l, end)
				at = end
				continue
			}
			// From its two ends to its middle: SVG 1.1, appendix F.6.5
			tilt := math.to_radians(n[2])
			ts, tc := math.sincos(tilt)
			half := (at - end) / 2
			p := Point{tc * half.x + ts * half.y, -ts * half.x + tc * half.y}
			if far := (p.x * p.x) / (r.x * r.x) + (p.y * p.y) / (r.y * r.y); far > 1 do r *= math.sqrt(far)
			below := r.x * r.x * p.y * p.y + r.y * r.y * p.x * p.x
			k := math.sqrt(max((r.x * r.x * r.y * r.y - below) / below, 0))
			if (n[3] != 0) == (n[4] != 0) do k = -k
			q := Point{k * r.x * p.y / r.y, -k * r.y * p.x / r.x}
			middle := (at + end) / 2
			c := Point{tc * q.x - ts * q.y + middle.x, ts * q.x + tc * q.y + middle.y}
			from := math.atan2((p.y - q.y) / r.y, (p.x - q.x) / r.x)
			turn := math.atan2((-p.y - q.y) / r.y, (-p.x - q.x) / r.x) - from
			if n[4] != 0 && turn < 0 do turn += math.TAU
			if n[4] == 0 && turn > 0 do turn -= math.TAU
			turn_to(&l, c, r, tilt, from, turn, near)
			l.points[len(l.points) - 1] = end
			at = end
		}
	}
	return l
}

// --- edges ----------------------------------------------------------------------------------

@(private="file")
Edge :: struct {
	y0, y1: f32,    // y0 < y1
	x, slope: f32,  // x at y0
	now: f32,       // on the line that is looked at
	dir: i32,
}

@(private="file")
add_edge :: proc(edges: ^[dynamic]Edge, a, b: Point) {
	FAR :: 1e6 // f32 is still exact enough there
	a := Point{clamp(a.x, -FAR, FAR), clamp(a.y, -FAR, FAR)}
	b := Point{clamp(b.x, -FAR, FAR), clamp(b.y, -FAR, FAR)}
	dir: i32 = 1
	if a.y > b.y {
		a, b = b, a
		dir = -1
	}
	y0, y1 := f32(a.y), f32(b.y)
	if y0 == y1 do return
	append(edges, Edge{y0 = y0, y1 = y1, x = f32(a.x), slope = f32((b.x - a.x) / (b.y - a.y)), dir = dir})
}

@(private="file")
new_edges :: proc() -> [dynamic]Edge { return make([dynamic]Edge, 0, 64, context.temp_allocator) }

@(private="file")
fill_edges :: proc(l: ^Lines, m: Matrix) -> [dynamic]Edge {
	edges := new_edges()
	for line in l.lines {
		p := l.points[line.first:][:line.count]
		last := apply(m, p[len(p) - 1])
		for q in p {
			now := apply(m, q)
			add_edge(&edges, last, now)
			last = now
		}
	}
	return edges
}

@(private="file")
Stroke :: struct {
	edges: [dynamic]Edge,
	m:     Matrix,
	half:  f64,
	near:  f64,
	join:  int,
	miter: f64,
}

// All around in the same direction, so that where two overlap is inside too
@(private="file")
add_shape :: proc(s: ^Stroke, points: ..Point) {
	area: f64
	last := points[len(points) - 1]
	for p in points {
		area += last.x * p.y - last.y * p.x
		last = p
	}
	n := len(points)
	for i in 0 ..< n {
		a, b := points[i], points[(i + 1) % n]
		if area < 0 do a, b = b, a
		add_edge(&s.edges, apply(s.m, a), apply(s.m, b))
	}
}

@(private="file")
add_disc :: proc(s: ^Stroke, c: Point) {
	n := 6
	if s.half > s.near do n = clamp(int(math.ceil(math.PI / math.acos(1 - s.near / s.half))), 6, 256)
	last := apply(s.m, c + {s.half, 0})
	for i in 1 ..= n {
		sin, cos := math.sincos(math.TAU * f64(i) / f64(n))
		now := apply(s.m, c + {s.half * cos, s.half * sin})
		add_edge(&s.edges, last, now)
		last = now
	}
}

@(private="file")
unit :: proc(a, b: Point) -> Point {
	d := b - a
	return d / math.hypot(d.x, d.y)
}

@(private="file")
add_join :: proc(s: ^Stroke, p, u, v: Point) { // from direction u to v
	cross, dot := u.x * v.y - u.y * v.x, u.x * v.x + u.y * v.y
	if abs(cross) < 1e-9 && dot > 0 do return
	side := s.half if cross < 0 else -s.half
	a, b := p + side * Point{-u.y, u.x}, p + side * Point{-v.y, v.x}
	small := dot > 0.97 // as between the pieces of a curve: a point is cheap there and looks the same
	if s.join == 1 && !small {
		add_disc(s, p)
		return
	}
	// how far the corner is from p, in halves of the width: 1 / cos of half the angle
	if c := math.sqrt(max((1 + dot) / 2, 0)); (s.join == 0 || small) && c > 1e-6 && 1 / c <= max(s.miter, 1.02 if small else 0) {
		mid := (a + b) / 2 - p
		add_shape(s, p, a, p + mid / (c * c), b)
		return
	}
	add_shape(s, p, a, b)
}

@(private="file")
stroke_line :: proc(s: ^Stroke, points: []Point, closed: bool, cap: int) {
	// Without steps that go nowhere
	p := make([dynamic]Point, 0, len(points), context.temp_allocator)
	for q in points do if len(p) == 0 || math.hypot(q.x - p[len(p) - 1].x, q.y - p[len(p) - 1].y) > 1e-9 do append(&p, q)
	if closed && len(p) > 1 && math.hypot(p[0].x - p[len(p) - 1].x, p[0].y - p[len(p) - 1].y) <= 1e-9 do pop(&p)
	n := len(p)
	h := s.half
	if n == 1 {
		if len(points) < 2 && !closed do return
		if cap == 1 do add_disc(s, p[0])
		if cap == 2 do add_shape(s, p[0] + {-h, -h}, p[0] + {h, -h}, p[0] + {h, h}, p[0] + {-h, h})
		return
	}
	pieces := n if closed else n - 1

	// Where it hardly turns, as in a curve, two pieces share a corner on both sides. Then they need
	// no join, and what is between them needs no edges.
	shared := make([]Point, n, context.temp_allocator)
	smooth := make([]bool, n, context.temp_allocator)
	for i in 0 ..< n {
		if !closed && (i == 0 || i == n - 1) do continue
		before, after := p[(i + n - 1) % n], p[(i + 1) % n]
		u, v := unit(before, p[i]), unit(p[i], after)
		if u.x * v.x + u.y * v.y < 0.97 do continue
		mid := (Point{-u.y, u.x} + Point{-v.y, v.x}) / 2
		m2 := mid.x * mid.x + mid.y * mid.y
		// on the inside it must not turn back
		if h * math.sqrt(max(1 / m2 - 1, 0)) > 0.5 * min(math.hypot(p[i].x - before.x, p[i].y - before.y), math.hypot(after.x - p[i].x, after.y - p[i].y)) do continue
		shared[i], smooth[i] = mid * (h / m2), true
	}

	first, last: Point
	for i in 0 ..< pieces {
		k := (i + 1) % n
		a, b := p[i], p[k]
		u := unit(a, b)
		side := h * Point{-u.y, u.x}
		if i == 0 do first = u
		else if !smooth[i] do add_join(s, a, last, u)
		last = u
		if cap == 2 && !closed {
			if i == 0 do a -= u * h
			if i == pieces - 1 do b += u * h
		}
		at_a := shared[i] if smooth[i] else side
		at_b := shared[k] if smooth[k] else side
		// around in the same direction as add_shape
		a0, a1, b0, b1 := apply(s.m, a - at_a), apply(s.m, a + at_a), apply(s.m, b - at_b), apply(s.m, b + at_b)
		add_edge(&s.edges, a0, b0)
		add_edge(&s.edges, b1, a1)
		if !smooth[i] do add_edge(&s.edges, a1, a0)
		if !smooth[k] do add_edge(&s.edges, b0, b1)
	}
	if closed {
		if !smooth[0] do add_join(s, p[0], last, first)
	} else if cap == 1 {
		add_disc(s, p[0])
		add_disc(s, p[n - 1])
	}
}

// `wider`: for picking, on each side, in the units of the picture
@(private="file")
stroke_edges :: proc(l: ^Lines, r: ^Row, m: Matrix, near: f64, dash: []f64, wider: f64 = 0) -> [dynamic]Edge {
	s := Stroke{edges = new_edges(), m = m, half = r.width / 2 + wider / scale_of(m), near = near, join = r.join, miter = r.miter}
	total: f64
	for d in dash do total += max(d, 0)
	for line in l.lines {
		p := l.points[line.first:][:line.count]
		if total <= 1e-9 {
			stroke_line(&s, p, line.closed, r.cap)
			continue
		}
		length: f64
		for i in 1 ..< len(p) do length += math.hypot(p[i].x - p[i - 1].x, p[i].y - p[i - 1].y)
		if length / total * f64(len(dash)) > 100_000 { // finer than anyone can see
			stroke_line(&s, p, line.closed, r.cap)
			continue
		}
		whole := total * (2 if len(dash) % 2 == 1 else 1)
		left := math.mod(r.dash_offset, whole)
		if left < 0 do left += whole
		k := 0
		for left >= max(dash[k % len(dash)], 0) {
			left -= max(dash[k % len(dash)], 0)
			k += 1
		}
		left = max(dash[k % len(dash)], 0) - left // what is left of piece k
		piece := make([dynamic]Point, 0, 16, context.temp_allocator)
		append(&piece, p[0])
		for i in 1 ..< len(p) + (1 if line.closed else 0) {
			a, b := p[i - 1], p[i % len(p)]
			long := math.hypot(b.x - a.x, b.y - a.y)
			if long <= 1e-12 do continue
			done: f64
			for long - done > left {
				done += left
				at := a + (b - a) * (done / long)
				append(&piece, at)
				if k % 2 == 0 do stroke_line(&s, piece[:], false, r.cap)
				clear(&piece)
				append(&piece, at)
				k += 1
				left = max(dash[k % len(dash)], 0)
			}
			left -= long - done
			append(&piece, b)
		}
		if k % 2 == 0 && len(piece) > 1 do stroke_line(&s, piece[:], false, r.cap)
	}
	return s.edges
}

// --- from edges to pixels -------------------------------------------------------------------

@(private="file")
Paint_Kind :: enum { Plain, Linear, Radial, Picture, Layer }

@(private="file")
Paint :: struct {
	kind:    Paint_Kind,
	color:   [4]f32,        // Plain: premultiplied, 0..1
	alpha:   f32,
	back:    Matrix,        // from pixels to 0..1 along the gradient, or to pixels of the picture
	spread:  int,           // pad, reflect, repeat
	focus:   Point,         // Radial, whose circle is the one around 0, 0 with radius 1
	table:   [][4]f32,
	pixels:  []u8,          // Picture, Layer
	w, h:    int,
	samples: int,           // Picture: this many across and down for each pixel
}

@(private="file")
Layer :: struct {
	pixels: []u8,
	x0, y0, x1, y1: int, // what was painted on
	opacity: f64,
	clip:    [dynamic]Edge, // empty and `cut`: nothing shows
	cut:     bool,
}

@(private="file")
Canvas :: struct {
	w, h:    int,
	layers:  [dynamic]Layer,
	spare:   [dynamic][]u8, // all clear
	cover:   []f32,
	active:  [dynamic]Edge,
}

@(private="file")
layer_color :: #force_inline proc(p: []u8, at: int) -> [4]f32 {
	return {f32(p[at]), f32(p[at + 1]), f32(p[at + 2]), f32(p[at + 3])} / 255
}

@(private="file")
paint_at :: proc(p: ^Paint, x, y: int) -> [4]f32 {
	switch p.kind {
	case .Plain:
		return p.color
	case .Layer:
		return layer_color(p.pixels, (y * p.w + x) * 4)
	case .Picture:
		sum: [4]f32
		n := p.samples
		for j in 0 ..< n do for i in 0 ..< n {
			q := apply(p.back, {f64(x) + (f64(i) + 0.5) / f64(n), f64(y) + (f64(j) + 0.5) / f64(n)}) - 0.5
			fx, fy := math.floor(q.x), math.floor(q.y)
			tx, ty := f32(q.x - fx), f32(q.y - fy)
			ix, iy := int(clamp(fx, -1, f64(p.w))), int(clamp(fy, -1, f64(p.h)))
			corner :: proc(p: ^Paint, x, y: int) -> [4]f32 {
				c := layer_color(p.pixels, (clamp(y, 0, p.h - 1) * p.w + clamp(x, 0, p.w - 1)) * 4)
				c.rgb *= c.a
				return c
			}
			sum += (corner(p, ix, iy) * (1 - tx) + corner(p, ix + 1, iy) * tx) * (1 - ty) +
			       (corner(p, ix, iy + 1) * (1 - tx) + corner(p, ix + 1, iy + 1) * tx) * ty
		}
		return sum / f32(n * n)
	case .Linear, .Radial:
		q := apply(p.back, {f64(x) + 0.5, f64(y) + 0.5})
		t := q.x
		if p.kind == .Radial {
			// where the ray from the focus through q meets the circle
			d := q - p.focus
			dd := d.x * d.x + d.y * d.y
			if dd <= 1e-18 {
				t = 0
			} else {
				ed := p.focus.x * d.x + p.focus.y * d.y
				ee := p.focus.x * p.focus.x + p.focus.y * p.focus.y - 1
				t = dd / (math.sqrt(max(ed * ed - dd * ee, 0)) - ed)
			}
		}
		switch p.spread {
		case 1:
			t = abs(math.mod(t, 2))
			if t > 1 do t = 2 - t
		case 2:
			t -= math.floor(t)
		}
		return p.table[int(clamp(t, 0, 1) * f64(len(p.table) - 1) + 0.5)]
	}
	return {}
}

@(private="file")
fill :: proc(c: ^Canvas, edges: []Edge, even_odd: bool, p: ^Paint) {
	if len(edges) == 0 || p.alpha <= 0 do return
	top, bottom := edges[0].y0, edges[0].y1
	for e in edges {
		top = min(top, e.y0)
		bottom = max(bottom, e.y1)
	}
	if bottom <= 0 || top >= f32(c.h) do return
	slice.sort_by(edges, proc(a, b: Edge) -> bool { return a.y0 < b.y0 })
	layer := &c.layers[len(c.layers) - 1]
	active := &c.active
	clear(active)
	next := 0
	wide := f32(c.w)
	solid := p.kind == .Plain && p.color.a * p.alpha >= 0.9995 // nothing of what is below shows
	ink := [4]u8{u8(p.color.r * 255 + 0.5), u8(p.color.g * 255 + 0.5), u8(p.color.b * 255 + 0.5), 255}

	for y in max(int(math.floor(top)), 0) ..< min(int(math.ceil(bottom)), c.h) {
		// Those that this row touches. They stay in order, so sorting is mostly looking
		keep := 0
		for e in active do if e.y1 > f32(y) {
			active[keep] = e
			keep += 1
		}
		resize(active, keep)
		for next < len(edges) && edges[next].y0 < f32(y + 1) {
			e := edges[next]
			next += 1
			if e.y1 <= f32(y) do continue
			e.now = e.x + (max(f32(y), e.y0) - e.y0) * e.slope
			append(active, e)
		}
		if len(active) - keep > 16 do slice.sort_by(active[:], proc(a, b: Edge) -> bool { return a.now < b.now })

		x0, x1 := c.w, 0
		for s in 0 ..< VECTOR_LINES {
			sy := f32(y) + (f32(s) + 0.5) / VECTOR_LINES
			for i in 0 ..< len(active) {
				e := active[i]
				e.now = e.x + (sy - e.y0) * e.slope
				j := i
				for j > 0 && active[j - 1].now > e.now {
					active[j] = active[j - 1]
					j -= 1
				}
				active[j] = e
			}
			around: i32
			from: f32
			for &e in active {
				if sy < e.y0 || sy >= e.y1 do continue
				was := (around & 1 if even_odd else around) != 0
				around += e.dir
				now := (around & 1 if even_odd else around) != 0
				if now && !was do from = e.now
				if !was || now do continue
				a, b := clamp(from, 0, wide), clamp(e.now, 0, wide)
				if b <= a do continue
				// Only where the cover changes from pixel to pixel; it is summed up below
				i, j := int(a), int(b)
				x0, x1 = min(x0, i), max(x1, j + 1)
				if i == j {
					c.cover[i] += b - a
					c.cover[i + 1] -= b - a
				} else {
					first, last := f32(i + 1) - a, b - f32(j)
					c.cover[i] += first
					c.cover[i + 1] += 1 - first
					c.cover[j] += last - 1
					c.cover[j + 1] -= last
				}
			}
		}
		if x1 == 0 do continue

		sum: f32
		for x in x0 ..< min(x1, c.w) {
			sum += c.cover[x]
			c.cover[x] = 0
			a := min(sum * (1.0 / VECTOR_LINES), 1)
			if a < 0.002 do continue
			if a > 0.998 {
				if solid {
					(^[4]u8)(&layer.pixels[(y * c.w + x) * 4])^ = ink
					continue
				}
				a = 1
			}
			a *= p.alpha
			color := (p.color if p.kind == .Plain else paint_at(p, x, y)) * a
			if color.a <= 0 do continue
			to := (^[4]u8)(&layer.pixels[(y * c.w + x) * 4])
			if color.a < 0.9995 {
				under := 1 - color.a
				color += {f32(to[0]), f32(to[1]), f32(to[2]), f32(to[3])} * (under / 255)
			}
			color = color * 255 + 0.5
			to^ = {u8(min(color.r, 255)), u8(min(color.g, 255)), u8(min(color.b, 255)), u8(min(color.a, 255))}
		}
		for x in c.w ..= c.w + 1 do c.cover[x] = 0
		c.cover[x1] = 0
		layer.x0, layer.x1 = min(layer.x0, x0), max(layer.x1, min(x1, c.w))
		layer.y0, layer.y1 = min(layer.y0, y), max(layer.y1, y + 1)
	}
}

@(private="file")
push_layer :: proc(c: ^Canvas, opacity: f64) {
	pixels: []u8
	if len(c.spare) > 0 do pixels = pop(&c.spare); else do pixels = make([]u8, c.w * c.h * 4)
	append(&c.layers, Layer{pixels = pixels, x0 = c.w, y0 = c.h, opacity = opacity})
}

@(private="file")
pop_layer :: proc(c: ^Canvas) {
	l := pop(&c.layers)
	if l.x1 > l.x0 && l.y1 > l.y0 {
		p := Paint{kind = .Layer, alpha = f32(l.opacity), pixels = l.pixels, w = c.w, h = c.h}
		edges := l.clip
		if !l.cut {
			edges = new_edges()
			add_edge(&edges, {f64(l.x0), f64(l.y1)}, {f64(l.x0), f64(l.y0)})
			add_edge(&edges, {f64(l.x1), f64(l.y0)}, {f64(l.x1), f64(l.y1)})
		}
		fill(c, edges[:], false, &p)
		for y in l.y0 ..< l.y1 do slice.zero(l.pixels[(y * c.w + l.x0) * 4:(y * c.w + l.x1) * 4])
	}
	append(&c.spare, l.pixels)
}

// The numbers of a gradient: radial, x1 y1 x2 y2 radius, spread, absolute, a matrix, and then for
// each colour its place, 0xRRGGBB and alpha
@(private="file")
GRADIENT_NUMBERS :: 14

@(private="file")
gradient_paint :: proc(n: []f64, m: Matrix, lo, hi: Point, alpha: f64) -> (p: Paint, ok: bool) {
	if len(n) < GRADIENT_NUMBERS + 3 do return
	for x in n do if math.is_nan(x) || math.is_inf(x) do return
	stops := n[GRADIENT_NUMBERS:]
	count := len(stops) / 3
	p.kind, p.alpha, p.spread = .Radial if n[0] != 0 else .Linear, f32(alpha), int(n[6])
	p.table = make([][4]f32, 256, context.temp_allocator)
	color :: proc(stop: []f64) -> [4]f32 {
		c := plain(int(stop[1]))
		return {c.r, c.g, c.b, f32(clamp(stop[2], 0, 1))}
	}
	k := 0
	for &out, i in p.table {
		t := f64(i) / 255
		for k < count && stops[k * 3] <= t do k += 1
		if k == 0 {
			out = color(stops)
		} else if k == count {
			out = color(stops[(count - 1) * 3:])
		} else {
			a, b := stops[(k - 1) * 3:], stops[k * 3:]
			part := f32((t - a[0]) / (b[0] - a[0]))
			out = color(a) * (1 - part) + color(b) * part
		}
		out.rgb *= out.a
	}

	to := m
	if n[7] == 0 do to = mul(to, {hi.x - lo.x, 0, 0, hi.y - lo.y, lo.x, lo.y})
	to = mul(to, {n[8], n[9], n[10], n[11], n[12], n[13]})
	if p.kind == .Linear {
		d := Point{n[3] - n[1], n[4] - n[2]}
		to = mul(to, {d.x, d.y, -d.y, d.x, n[1], n[2]})
	} else {
		if n[5] > 0 {
			p.focus = (Point{n[3], n[4]} - Point{n[1], n[2]}) / n[5]
			if far := math.hypot(p.focus.x, p.focus.y); far > 0.99 do p.focus *= 0.99 / far
		}
		to = mul(to, {n[5], 0, 0, n[5], n[1], n[2]})
	}
	p.back, ok = inverse(to)
	if !ok { // no way to go: all in the last colour
		last := p.table[255]
		return Paint{kind = .Plain, color = last, alpha = f32(alpha)}, true
	}
	return
}

@(private="file")
plain :: proc(color: int) -> [4]f32 {
	return {f32((color >> 16) & 255) / 255, f32((color >> 8) & 255) / 255, f32(color & 255) / 255, 1}
}

// --- the tree, as rows ----------------------------------------------------------------------

@(private="file")
Walk :: struct {
	rows, lists: []Value,
	ms:          [dynamic]Matrix,
	at:          int,
}

@(private="file")
new_walk :: proc(rows, lists: Value) -> (w: Walk) {
	w.rows, w.lists = as_slice(rows), as_slice(lists)
	w.ms = make([dynamic]Matrix, 0, 16, context.temp_allocator)
	append(&w.ms, IDENTITY)
	w.at = -1
	return
}

@(private="file")
list_of :: proc(w: ^Walk, at: int) -> []f64 {
	if at < 0 || at >= len(w.lists) do return nil
	return floats(w.lists[at])
}

@(private="file")
next_row :: proc(w: ^Walk) -> (r: Row, m: Matrix, more: bool) {
	for {
		w.at += 1
		if w.at >= len(w.rows) do return
		ok: bool
		if r, ok = read_row(w.rows[w.at]); ok do break
		// With a number that is none: what is in it goes too
		if n := floats(w.rows[w.at]); len(n) > 0 && n[0] == 1 {
			for depth := 1; depth > 0 && w.at + 1 < len(w.rows); {
				w.at += 1
				kind := floats(w.rows[w.at])[0]
				if kind == 1 do depth += 1
				if kind == 2 do depth -= 1
			}
		}
	}
	if r.kind == .Leave {
		if len(w.ms) > 1 do pop(&w.ms)
		return r, w.ms[len(w.ms) - 1], true
	}
	m = mul(w.ms[len(w.ms) - 1], r.m)
	if r.kind == .Enter do append(&w.ms, m)
	return r, m, true
}

@(private="file")
near_of :: proc(m: Matrix) -> f64 { return 0.03 / scale_of(m) } // pixels

@(private="file")
strokes :: proc(r: ^Row) -> bool { return (r.stroke >= 0 || r.stroke_gradient >= 0) && r.width > 0 && r.stroke_alpha > 0 }

@(private)
register_vector :: proc(vm: ^VM) {
	vm_add_module(vm, "loki:vector", VECTOR_MODULE)

	// w, h, background, rows, lists, pictures
	vm_bind(vm, "vector.draw", proc(vm: ^VM, a: []Value) -> Value {
		w, h := int(a[0].i), int(a[1].i)
		if w < 1 || h < 1 || w > 16384 || h > 16384 || w * h > 64 * 1024 * 1024 {
			vm_raise(vm, "vector: a picture can't be %d x %d pixels", w, h)
			return {}
		}
		runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
		c := Canvas{w = w, h = h, cover = make([]f32, w + 2)}
		defer {
			for l in c.layers do delete(l.pixels)
			for p in c.spare do delete(p)
			delete(c.layers)
			delete(c.spare)
			delete(c.cover)
			delete(c.active)
		}
		push_layer(&c, 1)
		if back := a[2].i; back >= 0 {
			color := [4]u8{u8(back >> 16), u8(back >> 8), u8(back), 255}
			slice.fill(slice.reinterpret([][4]u8, c.layers[0].pixels), color)
		}

		pictures := as_slice(a[5])
		walk := new_walk(a[3], a[4])
		opened := make([dynamic]bool, context.temp_allocator) // which groups have a layer
		for {
			r, _ := next_row(&walk) or_break
			m := walk.ms[len(walk.ms) - 1]
			if r.kind == .Shape do m = mul(m, r.m)
			near := near_of(m)
			if r.kind == .Leave {
				if len(opened) > 0 && pop(&opened) do pop_layer(&c)
				continue
			}
			layered := r.clip >= 0 || r.opacity < 1 && (r.kind == .Enter || strokes(&r) && (r.fill >= 0 || r.fill_gradient >= 0 || r.picture >= 0))
			if layered {
				push_layer(&c, r.opacity)
				if r.clip >= 0 {
					l := flatten(list_of(&walk, r.clip), near)
					top := &c.layers[len(c.layers) - 1]
					top.clip, top.cut = fill_edges(&l, m), true
				}
			}
			if r.kind == .Enter {
				append(&opened, layered)
				continue
			}
			alpha := 1 if layered else r.opacity

			l := flatten(list_of(&walk, r.path), near)
			lo, hi := box_of(&l)
			if (r.fill >= 0 || r.fill_gradient >= 0 || r.picture >= 0) && r.fill_alpha > 0 {
				p := Paint{color = plain(r.fill), alpha = f32(alpha * r.fill_alpha)}
				ok := r.fill >= 0
				if r.fill_gradient >= 0 do p, ok = gradient_paint(list_of(&walk, r.fill_gradient), m, lo, hi, alpha * r.fill_alpha)
				edges := fill_edges(&l, m)
				if ok do fill(&c, edges[:], r.even_odd, &p)
				if r.picture >= 0 && r.picture < len(pictures) {
					n := list_of(&walk, r.picture_size) // its size, and the part of it to show
					if len(n) == 6 && n[0] >= 1 && n[1] >= 1 && hi.x > lo.x && hi.y > lo.y {
						q := Paint{kind = .Picture, alpha = p.alpha if ok else f32(alpha * r.fill_alpha), w = int(n[0]), h = int(n[1]), pixels = as_bytes(pictures[r.picture])}
						to := mul(m, {(hi.x - lo.x) / n[4], 0, 0, (hi.y - lo.y) / n[5], lo.x, lo.y})
						to = mul(to, {1, 0, 0, 1, -n[2], -n[3]})
						fine: bool
						q.back, fine = inverse(to)
						if fine && len(q.pixels) >= q.w * q.h * 4 {
							q.samples = clamp(int(scale_of(q.back) + 0.5), 1, 4)
							again := fill_edges(&l, m)
							fill(&c, again[:], r.even_odd, &q)
						}
					}
				}
			}
			if strokes(&r) {
				p := Paint{color = plain(r.stroke), alpha = f32(alpha * r.stroke_alpha)}
				ok := r.stroke >= 0
				if r.stroke_gradient >= 0 do p, ok = gradient_paint(list_of(&walk, r.stroke_gradient), m, lo, hi, alpha * r.stroke_alpha)
				edges := stroke_edges(&l, &r, m, near, list_of(&walk, r.dash))
				if ok do fill(&c, edges[:], false, &p)
			}
			if layered do pop_layer(&c)
		}
		for len(c.layers) > 1 do pop_layer(&c)

		out := c.layers[0].pixels
		if a[2].i < 0 do for &p in slice.reinterpret([][4]u8, out) {
			if p.a == 0 || p.a == 255 do continue
			k := 255 / f32(p.a)
			for i in 0 ..< 3 do p[i] = u8(min(f32(p[i]) * k + 0.5, 255))
		}
		return vm_binary(vm, out)
	})

	// The row of what is on top at x, y, or -1
	vm_bind(vm, "vector.hit", proc(vm: ^VM, a: []Value) -> Value {
		runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
		inside :: proc(edges: []Edge, even_odd: bool, p: Point) -> bool {
			around: i32
			x, y := f32(p.x), f32(p.y)
			for e in edges do if e.y0 <= y && y < e.y1 && e.x + (y - e.y0) * e.slope <= x do around += e.dir
			return (around & 1 if even_odd else around) != 0
		}
		p := Point{as_float(a[2]), as_float(a[3])}
		slack := max(as_float(a[4]), 0)
		found := -1
		walk := new_walk(a[0], a[1])
		outside := make([dynamic]bool, context.temp_allocator) // of the clips of the groups
		append(&outside, false)
		for {
			r, m := next_row(&walk) or_break
			if r.kind == .Leave {
				if len(outside) > 1 do pop(&outside)
				continue
			}
			near := near_of(m)
			out := outside[len(outside) - 1]
			if !out && r.clip >= 0 {
				l := flatten(list_of(&walk, r.clip), near)
				edges := fill_edges(&l, m)
				out = !inside(edges[:], false, p)
			}
			if r.kind == .Enter {
				append(&outside, out)
				continue
			}
			if out do continue
			l := flatten(list_of(&walk, r.path), near)
			if r.box {
				back, ok := inverse(m)
				if !ok do continue
				lo, hi := box_of(&l)
				q, more := apply(back, p), r.width / 2 + slack / scale_of(m)
				if q.x >= lo.x - more && q.y >= lo.y - more && q.x <= hi.x + more && q.y <= hi.y + more do found = walk.at
				continue
			}
			hit := false
			if r.fill >= 0 || r.fill_gradient >= 0 || r.picture >= 0 {
				edges := fill_edges(&l, m)
				hit = inside(edges[:], r.even_odd, p)
			}
			if !hit && strokes(&r) {
				edges := stroke_edges(&l, &r, m, near, nil, slack) // the gaps between dashes count too
				hit = inside(edges[:], false, p)
			}
			if hit do found = walk.at
		}
		return val_int(i64(found))
	})

	// x1, y1, x2, y2 of all that is painted, without clips; or nothing
	vm_bind(vm, "vector.box", proc(vm: ^VM, a: []Value) -> Value {
		runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
		lo, hi := Point{max(f64), max(f64)}, Point{min(f64), min(f64)}
		walk := new_walk(a[0], a[1])
		for {
			r, m := next_row(&walk) or_break
			if r.kind != .Shape do continue
			near := near_of(m)
			l := flatten(list_of(&walk, r.path), near)
			if len(l.points) == 0 do continue
			for q in l.points {
				p := apply(m, q)
				lo, hi = {min(lo.x, p.x), min(lo.y, p.y)}, {max(hi.x, p.x), max(hi.y, p.y)}
			}
			if !strokes(&r) do continue
			for e in stroke_edges(&l, &r, m, near, nil) {
				end := f64(e.x + (e.y1 - e.y0) * e.slope)
				lo = {min(lo.x, f64(e.x), end), min(lo.y, f64(e.y0))}
				hi = {max(hi.x, f64(e.x), end), max(hi.y, f64(e.y1))}
			}
		}
		if hi.x < lo.x do return vm_new_slice(vm, "float", nil)
		items := make([]Value, 4, context.temp_allocator)
		for x, i in ([4]f64{lo.x, lo.y, hi.x, hi.y}) do items[i] = val_float(x)
		return vm_new_slice(vm, "float", items)
	})

	// A number that is another one when the picture would be
	vm_bind(vm, "vector.mark", proc(vm: ^VM, a: []Value) -> Value {
		h: u64 = 0xcbf29ce484222325
		add :: #force_inline proc(h: ^u64, x: u64) {
			h^ = (h^ ~ x) * 0x9E3779B97F4A7C15
			h^ ~= h^ >> 32
		}
		for v in a[:3] do for list in as_slice(v) {
			n := slice_len(list)
			add(&h, u64(n))
			for i in 0 ..< n do add(&h, transmute(u64)as_float(slice_get(list, i)))
		}
		for v in as_slice(a[3]) {
			b := as_bytes(v)
			words := slice.reinterpret([]u32, b[:len(b) / 4 * 4])
			add(&h, u64(len(b)))
			for x in words do add(&h, u64(x))
		}
		return val_int(transmute(i64)h)
	})

	// All numbers in a text, whatever is between them
	vm_bind(vm, "vector.numbers", proc(vm: ^VM, a: []Value) -> Value {
		runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
		s := str_view(a[0])
		items := make([dynamic]Value, context.temp_allocator)
		for i := 0; i < len(s); {
			if x, ok := vector_number(s, &i); ok do append(&items, val_float(x)); else do i += 1
		}
		return vm_new_slice(vm, "float", items[:])
	})

	// A path as straight lines, after a matrix
	vm_bind(vm, "vector.bent", proc(vm: ^VM, a: []Value) -> Value {
		runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
		path, n := floats(a[0]), floats(a[1])
		if len(n) != 6 do return vm_new_slice(vm, "float", nil)
		rough := flatten(path, 1e30)
		lo, hi := box_of(&rough)
		l := flatten(path, max(hi.x - lo.x, hi.y - lo.y, 1e-6) / 5000)
		m := Matrix{n[0], n[1], n[2], n[3], n[4], n[5]}
		items := make([dynamic]Value, 0, len(l.points) * 3 + len(l.lines), context.temp_allocator)
		for line in l.lines {
			for q, i in l.points[line.first:][:line.count] {
				p := apply(m, q)
				append(&items, val_float(0 if i == 0 else 1), val_float(p.x), val_float(p.y))
			}
			if line.closed do append(&items, val_float(4))
		}
		return vm_new_slice(vm, "float", items[:])
	})

	// An XML text in pieces: "<name" begins a tag, then "@name" and its value for each attribute, "=..." is
	// text and "/" ends the tag. Namespaces are cut off.
	vm_bind(vm, "vector.read_xml", proc(vm: ^VM, a: []Value) -> Value {
		runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
		out, err := vector_read_xml(str_view(a[0]))
		if err != "" do return vm_fail(vm, .Invalid, "%s", err)
		items := make([]Value, len(out), context.temp_allocator)
		for x, i in out do items[i] = vm_string(vm, x)
		return vm_new_slice(vm, "string", items)
	})

	vm_bind(vm, "vector.read_path", proc(vm: ^VM, a: []Value) -> Value {
		runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
		out, err := vector_read_path(str_view(a[0]))
		if err != "" do return vm_fail(vm, .Invalid, "%s", err)
		items := make([]Value, len(out), context.temp_allocator)
		for x, i in out do items[i] = val_float(x)
		return vm_new_slice(vm, "float", items)
	})
}

// The text of a path in SVG: "M10 10 h20 v20 z". What it gives is in STEP_NUMBERS.
@(private="file")
vector_read_path :: proc(s: string) -> (out: [dynamic]f64, err: string) {
	out = make([dynamic]f64, 0, len(s) / 2, context.temp_allocator)
	i := 0
	at, start, control: Point
	last: u8 // the step before, for S and T
	command: u8
	for {
		vector_skip(s, &i)
		if i >= len(s) do break
		where_ := i
		again := false
		switch s[i] {
		case 'a' ..= 'z', 'A' ..= 'Z':
			command = s[i]
			i += 1
		case:
			again = true
			if command == 0 || command | 32 == 'z' do return out, fmt.tprintf("path: a command like M or L should be at %d, not '%c'", i + 1, rune(s[i]))
		}
		kind := command | 32
		count: int
		switch kind {
		case 'm', 'l', 't': count = 2
		case 'h', 'v':      count = 1
		case 'c':           count = 6
		case 's', 'q':      count = 4
		case 'a':           count = 7
		case 'z':           count = 0
		case: return out, fmt.tprintf("path: there is no command '%c' (at %d)", rune(command), where_ + 1)
		}
		if len(out) == 0 && kind != 'm' do return out, "path: the first command has to be M"
		n: [7]f64
		for k in 0 ..< count {
			if kind == 'a' && (k == 3 || k == 4) { // flags need nothing between them
				vector_skip(s, &i)
				if i >= len(s) || s[i] != '0' && s[i] != '1' do return out, fmt.tprintf("path: a 0 or 1 should be at %d", i + 1)
				n[k] = f64(s[i] - '0')
				i += 1
				continue
			}
			ok: bool
			if n[k], ok = vector_number(s, &i); !ok do return out, fmt.tprintf("path: a number should be at %d", i + 1)
		}
		base := at if command >= 'a' else Point{}
		switch kind {
		case 'm':
			at = base + {n[0], n[1]}
			if again {
				append(&out, 1, at.x, at.y)
			} else {
				append(&out, 0, at.x, at.y)
				start = at
			}
		case 'l':
			at = base + {n[0], n[1]}
			append(&out, 1, at.x, at.y)
		case 'h':
			at.x = base.x + n[0]
			append(&out, 1, at.x, at.y)
		case 'v':
			at.y = base.y + n[0]
			append(&out, 1, at.x, at.y)
		case 'c', 's':
			first := base + {n[0], n[1]}
			rest := n[2:]
			if kind == 's' {
				first = 2 * at - control if last == 'c' || last == 's' else at
				rest = n[:]
			}
			control = base + {rest[0], rest[1]}
			at = base + {rest[2], rest[3]}
			append(&out, 3, first.x, first.y, control.x, control.y, at.x, at.y)
		case 'q', 't':
			rest := n[:]
			if kind == 't' {
				control = 2 * at - control if last == 'q' || last == 't' else at
			} else {
				control = base + {n[0], n[1]}
				rest = n[2:]
			}
			at = base + {rest[0], rest[1]}
			append(&out, 2, control.x, control.y, at.x, at.y)
		case 'a':
			at = base + {n[5], n[6]}
			append(&out, 7, n[0], n[1], n[2], n[3], n[4], at.x, at.y)
		case 'z':
			at = start
			append(&out, 4)
		}
		last = kind
	}
	return
}

@(private="file")
vector_skip :: proc(s: string, i: ^int) {
	for i^ < len(s) && (strings.is_space(rune(s[i^])) || s[i^] == ',') do i^ += 1
}

// "1.5.5" is two numbers, and so is "1-2"
@(private="file")
vector_number :: proc(s: string, i: ^int) -> (x: f64, ok: bool) {
	vector_skip(s, i)
	from := i^
	at := from
	digits :: proc(s: string, at: ^int) -> bool {
		was := at^
		for at^ < len(s) && s[at^] >= '0' && s[at^] <= '9' do at^ += 1
		return at^ > was
	}
	if at < len(s) && (s[at] == '-' || s[at] == '+') do at += 1
	some := digits(s, &at)
	if at < len(s) && s[at] == '.' {
		at += 1
		some = digits(s, &at) || some
	}
	if !some do return
	if at < len(s) && (s[at] == 'e' || s[at] == 'E') {
		end := at + 1
		if end < len(s) && (s[end] == '-' || s[end] == '+') do end += 1
		if digits(s, &end) do at = end
	}
	i^ = at
	return strconv.parse_f64(strings.trim_prefix(s[from:at], "+"))
}

@(private="file")
vector_read_xml :: proc(s: string) -> (out: [dynamic]string, err: string) {
	out = make([dynamic]string, 0, 256, context.temp_allocator)
	named := make(map[string]string, 8, context.temp_allocator) // <!ENTITY name "text">
	plain :: proc(s: string, named: map[string]string) -> string {
		if strings.index_byte(s, '&') < 0 do return s
		b := strings.builder_make(context.temp_allocator)
		for i := 0; i < len(s); {
			end := strings.index_byte(s[i:], ';')
			if s[i] != '&' || end < 0 || end > 40 {
				strings.write_byte(&b, s[i])
				i += 1
				continue
			}
			name := s[i + 1:i + end]
			switch name {
			case "amp":  strings.write_byte(&b, '&')
			case "lt":   strings.write_byte(&b, '<')
			case "gt":   strings.write_byte(&b, '>')
			case "quot": strings.write_byte(&b, '"')
			case "apos": strings.write_byte(&b, '\'')
			case:
				if strings.has_prefix(name, "#") {
					digits, base := name[1:], 10
					if len(name) > 2 && name[1] | 32 == 'x' do digits, base = name[2:], 16
					code, ok := strconv.parse_int(digits, base)
					if ok && code > 0 && code <= 0x10FFFF do strings.write_rune(&b, rune(code))
				} else if text, ok := named[name]; ok {
					strings.write_string(&b, text)
				}
			}
			i += end + 1
		}
		return strings.to_string(b)
	}
	space :: proc(c: u8) -> bool { return c == ' ' || c == '\t' || c == '\n' || c == '\r' }
	local :: proc(name: string) -> string { return name[strings.last_index_byte(name, ':') + 1:] }
	wrong :: proc(s: string, at: int, what: string) -> string { return fmt.tprintf("line %d: %s", strings.count(s[:min(at, len(s))], "\n") + 1, what) }

	open := make([dynamic]string, context.temp_allocator)
	i := 0
	if strings.has_prefix(s, "\uFEFF") do i = 3
	for i < len(s) {
		if s[i] != '<' {
			end := strings.index_byte(s[i:], '<')
			end = len(s) if end < 0 else i + end
			if text := s[i:end]; len(open) > 0 && strings.trim_space(text) != "" do append(&out, strings.concatenate({"=", plain(text, named)}, context.temp_allocator))
			i = end
			continue
		}
		rest := s[i:]
		past :: proc(s: string, end: string) -> int {
			at := strings.index(s, end)
			return len(s) if at < 0 else at + len(end)
		}
		switch {
		case strings.has_prefix(rest, "<!--"):
			i += past(rest, "-->")
			continue
		case strings.has_prefix(rest, "<![CDATA["):
			end := past(rest, "]]>")
			if len(open) > 0 && end >= 12 do append(&out, strings.concatenate({"=", rest[9:end - 3]}, context.temp_allocator))
			i += end
			continue
		case strings.has_prefix(rest, "<?"):
			i += past(rest, "?>")
			continue
		case strings.has_prefix(rest, "<!"):
			// <!DOCTYPE ... [ <!ENTITY a "b"> ]>
			end := past(rest, ">")
			if inner := strings.index_byte(rest, '['); inner >= 0 && inner < end {
				end = inner + past(rest[inner:], "]")
				list := rest[inner:end]
				for {
					at := strings.index(list, "<!ENTITY")
					if at < 0 do break
					list = list[at + 8:]
					parts := strings.split(list[:past(list, ">")], "\"", context.temp_allocator)
					if len(parts) >= 2 do named[strings.trim_space(parts[0])] = parts[1]
				}
				end += past(rest[end:], ">")
			}
			i += end
			continue
		case strings.has_prefix(rest, "</"):
			end := strings.index_byte(rest, '>')
			if end < 0 do return out, wrong(s, i, "a tag never ends")
			name := strings.trim_space(rest[2:end])
			if len(open) == 0 || open[len(open) - 1] != name do return out, wrong(s, i, fmt.tprintf("</%s> doesn't fit to what is open", name))
			pop(&open)
			append(&out, "/")
			i += end + 1
			continue
		}
		at := i
		i += 1
		from := i
		for i < len(s) && !space(s[i]) && s[i] != '>' && s[i] != '/' do i += 1
		name := s[from:i]
		if name == "" do return out, wrong(s, at, "a tag without a name")
		append(&out, strings.concatenate({"<", local(name)}, context.temp_allocator))
		for {
			for i < len(s) && space(s[i]) do i += 1
			if i >= len(s) do return out, wrong(s, at, fmt.tprintf("<%s never ends", name))
			if s[i] == '>' {
				i += 1
				append(&open, name)
				break
			}
			if s[i] == '/' {
				i += 1
				if i < len(s) && s[i] == '>' {
					i += 1
					append(&out, "/")
					break
				}
				continue
			}
			from = i
			for i < len(s) && !space(s[i]) && s[i] != '=' && s[i] != '>' && s[i] != '/' do i += 1
			key := s[from:i]
			for i < len(s) && space(s[i]) do i += 1
			if key == "" || i >= len(s) || s[i] != '=' do return out, wrong(s, from, fmt.tprintf("an attribute of <%s> has no value", name))
			i += 1
			for i < len(s) && space(s[i]) do i += 1
			if i >= len(s) || s[i] != '"' && s[i] != '\'' do return out, wrong(s, from, fmt.tprintf("the value of %s has no quotes", key))
			end := strings.index_byte(s[i + 1:], s[i])
			if end < 0 do return out, wrong(s, from, fmt.tprintf("the value of %s never ends", key))
			append(&out, strings.concatenate({"@", local(key)}, context.temp_allocator), plain(s[i + 1:][:end], named))
			i += end + 2
		}
	}
	if len(open) > 0 do return out, wrong(s, len(s), fmt.tprintf("<%s> is still open", open[len(open) - 1]))
	return
}
