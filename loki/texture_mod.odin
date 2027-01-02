package loki

import "base:runtime"
import "core:image"
import "core:image/jpeg"
import "core:image/png"
import "core:math"
import "core:os"
import "core:sync"
import "core:thread"

// ---------------------------------------------------------------------------
// loki:texture - pictures made from recipes: layers of patterns and noise
//
// Every pattern lives on a grid of whole cells, and what is random about a
// cell comes from hashing its number. That one rule makes all three kinds of
// picture: a tile wraps the cell numbers around, an endless plane goes on
// counting, and neighbouring chunks agree because they number cells alike.
// Positions are split into a cell (i64) and a place in it (f32), so chunks
// far from the start are as sharp as the first.
// ---------------------------------------------------------------------------

TEXTURE_MODULE :: `
// loki:texture - pictures made from recipes: layers of patterns and noise.
//
//     import "loki:texture";
//     texture.Recipe r = texture.Recipe{ .relief = 1, .layers = [
//         texture.Layer{ .pattern = .Noise, .across = 6, .colors = [0x3A3A40, 0x8A8A90] },
//         texture.pattern(.Bricks, texture.Layer{ .across = 4, .down = 8, .invert = true, .colors = [0x202020] }),
//     ]};
//     texture.Image a = texture.image(r, 640, 360);     // one picture
//     texture.Image b = texture.tile(r, 256);           // repeats without a seam
//     texture.Image c = texture.chunk(r, 5, -3, 128);   // a piece of an endless plane
//     texture.Image[] d = texture.frames(r, 256, 16);   // its loop, for layers that move
//
// Ready-made recipes are in std:art/shiny; sdl:textures puts an Image on the screen.
// Fields left at 0 mean the default in brackets.

enum Pattern {
    Solid,                      // 1 everywhere
    Checker, Stripes, Waves,    // hard squares, hard stripes, soft stripes
    Ramp, Radial, Conic,        // gradients: in a line, from the middle, around it
    Xor, Plasma,                // the old demo tricks
    Bricks, Tiles, Hexagons,    // 1 on the stones, 0 in the joints
    Dots, Rings,                // circles, and concentric rings inside each cell
    Cells, Cracks,              // random cells: high in their middles; the lines between them
    Truchet, Circuit,           // lines that wind, and lines with corners and pads
    Noise, Ridged, Billow,      // clouds, mountain ridges, puffs
    Grain,                      // a random value for every cell
    Custom,                     // your own function, in .custom
    ValueNoise,                 // smoothly interpolated random lattice values
    VoronoiF1, VoronoiF2, VoronoiGap, VoronoiFacet,
    TriangleWave,               // repeating triangle waveform
    UnevenBricks, UnevenBricks2, UnevenBricks3,
    SkewedBricks, SkewedUnevenBricks,
    ArcPavement, Cairo, CustomTiles,
    Weave, RandomWeave, DiagonalWeave, Mesh,
    Fibers, Runes, IChing, Scratches, Beehive,
}

enum Blend { Mix, Multiply, Screen, Add, Overlay, Alpha }   // Alpha: the value makes it see-through

struct Layer {
    Pattern pattern;
    int   across;       // cells in one tile (4)
    int   down;         // (as many as across). Stripes, Waves, Ramp and TriangleWave: 0 is 0; both make them lean
    int   octaves;      // Noise, Ridged, Billow: levels of detail (4)
    float gain;         // how strong each level is against the one before (0.5)
    float width;        // of lines, joints, dots or stripes, in cells
    float soft;         // of edges, in cells (0: one pixel)
    float jitter;       // how irregular cells, fibers and varied brick rows are, 0..1
    float warp;         // bends it by noise, up to this many cells
    int   warp_across;  // cells of that noise (as many as across)
    int   seed;         // layers with the same pattern, numbers and seed lie on each other
    bool  per_cell;     // one random value for each cell in place of its shape

    float low, high;    // stretches the values from low..high to 0..1 (0 and 1)
    float power;        // above 1 darkens the middle, below 1 brightens it (1)
    bool  invert;
    int   steps;        // only so many different values (0: smooth)
    bool  dither;       // mixes the steps in a fine pattern

    int[] colors;       // 0xRRGGBB, spread from 0 to 1. One colour: painted where the value is high. None: black to white
    Blend blend;
    float amount;       // how much of it, 0..1 (1)
    bool  mask;         // isn't painted itself: the next layer shows only where this one is high
    float height;       // raises the surface where the value is high, for the relief
    bool  bare;         // paints nothing: only its height and dull count

    float glow;         // shines by itself where it is painted, this bright. Only in the maps
    float dull;         // takes away the shine where the value is high, 0..1; below 0 gives it back. Only in the maps
    float shift_x;      // moves the pattern sideways, in cells (still tiles cleanly)
    float shift_y;      // moves the pattern downwards, in cells (still tiles cleanly)
    float angle;        // turns the pattern around the tile's middle, in degrees

    // How it moves while the recipe's time goes from 0 to 1. The end always fits to the start.
    float move_x, move_y;   // cells it goes in that time. Rounded so that a tile repeats: patterns with
                            // something random in them go whole tiles, the others whole cells
    float churn;            // whole turns of what is random in it: clouds boil, cells drift, lights of per_cell
                            // go on and off. Rings run outwards, Conic turns, Plasma flows
    float pulse;            // its glow fades by this much and comes back, 0..1. Only in the maps

    float(float, float) custom;   // Custom: gets a place in the tile; CustomTiles gets a place in each cell
}

// One pattern node makes one scalar signal; recipes compose its layers.
Layer pattern(Pattern kind, Layer args) {
    args.pattern = kind;
    return args;
}

struct Recipe {
    Layer[] layers;     // painted in order, from black
    float relief;       // light from the top left on the heights: 1 is normal
    int   seed;
    float time;         // for layers that move: 0..1 is one loop

    // the same with other random choices
    Recipe vary(int new_seed) { return Recipe{ .layers = layers, .relief = relief, .seed = new_seed, .time = time }; }
    // the same at another time of its loop
    Recipe at(float new_time) { return Recipe{ .layers = layers, .relief = relief, .seed = seed, .time = new_time }; }
    // true if it looks different at other times
    bool moves() {
        for (Layer l : layers) if (l.move_x != 0 || l.move_y != 0 || l.churn != 0 || l.pulse != 0) return true;
        return false;
    }
    // the same with one more layer on top
    Recipe plus(Layer l) {
        Layer[] all = [x for x in layers];
        all.push(l);
        return Recipe{ .layers = all, .relief = relief, .seed = seed, .time = time };
    }
}

class Image {
    int w, h;
    binary rgba;        // 4 bytes a pixel, from the top left

    // 0xRRGGBB
    int color(int x, int y) {
        int at = (y * w + x) * 4;
        return (int(rgba[at]) << 16) | (int(rgba[at + 1]) << 8) | int(rgba[at + 2]);
    }
    int alpha(int x, int y) { return int(rgba[(y * w + x) * 4 + 3]); }
}

// The picture in a PNG or JPEG file. It needs no window, so tools and threads can use it.
Image! decode(binary file) {
    binary all = try read_file(file);
    int w = int(all[0]) | (int(all[1]) << 8);
    int h = int(all[2]) | (int(all[3]) << 8);
    return Image{ .w = w, .h = h, .rgba = all[4:] };
}

// The same recipe for a surface that shaders light, as g3d.mapped() makes it.
class Maps {
    Image color;        // without the painted light of the relief
    Image normal;       // the heights as directions, green up. Alpha: how shiny it is
    Image glow;         // what shines by itself, on black
    Image orm;          // PBR: R ambient occlusion, G roughness, B metallic
    Image ao;           // independent ambient occlusion
    Image height;       // height/relief in RGB
    Image emissive;     // emitted light
}

// One picture. Its height is one tile; a wide one shows more of the plane.
Image image(Recipe r, int w, int h) { return make_image(r, w, h, h, 0, 0, false); }
// size x size pixels that repeat without a seam
Image tile(Recipe r, int size) { return make_image(r, size, size, size, 0, 0, true); }
// A piece of an endless plane. Its neighbours, cx + 1 and so on, fit to it.
Image chunk(Recipe r, int cx, int cy, int size) { return make_image(r, size, size, size, cx, cy, false); }

Maps image_maps(Recipe r, int w, int h) { return make_maps(r, w, h, h, 0, 0, false); }
Maps tile_maps(Recipe r, int size) { return make_maps(r, size, size, size, 0, 0, true); }
Maps chunk_maps(Recipe r, int cx, int cy, int size) { return make_maps(r, size, size, size, cx, cy, false); }
Maps pbr_maps(Recipe r, int size) { return make_maps(r, size, size, size, 0, 0, true); }

// Tiles that follow each other, the first after the last again.
Image[] frames(Recipe r, int size, int count) {
    Image[] out;
    for (int i = 0; i < count; i++) out.push(tile(r.at(float(i) / float(count)), size));
    return out;
}
Maps[] frames_maps(Recipe r, int size, int count) {
    Maps[] out;
    for (int i = 0; i < count; i++) out.push(tile_maps(r.at(float(i) / float(count)), size));
    return out;
}

// A normal map of a piece of land, or of anything else that has heights: w * h of them, row by row from the
// top left, step apart. One pixel for each. strength above 1 makes it steeper.
Image relief(float[] heights, int w, int h, float step, float strength = 1) {
    return Image{ .w = w, .h = h, .rgba = tilts(heights, w, h, step, strength) };
}

Image make_image(Recipe r, int w, int h, int unit, int cx, int cy, bool wraps) {
    return Image{ .w = w, .h = h, .rgba = paint(r, w, h, unit, cx, cy, wraps, false) };
}
Maps make_maps(Recipe r, int w, int h, int unit, int cx, int cy, bool wraps) {
    binary all = paint(r, w, h, unit, cx, cy, wraps, true);     // one after the other
    int size = w * h * 4;
    Image normal = Image{ .w = w, .h = h, .rgba = all[size:size * 2] };
    Image glow = Image{ .w = w, .h = h, .rgba = all[size * 2:] };
    return Maps{
        .color = Image{ .w = w, .h = h, .rgba = all[:size] },
        .normal = normal,
        .glow = glow,
        .orm = normal,
        .ao = normal,
        .height = normal,
        .emissive = glow,
    };
}
binary paint(Recipe r, int w, int h, int unit, int cx, int cy, bool wraps, bool maps) {
    float[] numbers;
    float[] colors;
    float[] fields;
    for (Layer l : r.layers) {
        int first = colors.len;
        for (int c : l.colors) colors.push(float(c));
        int field = -1;
        if (l.pattern == Pattern.Custom || l.pattern == Pattern.CustomTiles) {
            assert(l.custom != null, "texture: a Custom or CustomTiles layer needs its .custom function");
            field = fields.len;
            for (int y = -1; y <= h; y++) {
                for (int x = -1; x <= w; x++) {
                    float u = (float(x) + 0.5) / float(unit);
                    float v = (float(y) + 0.5) / float(unit);
                    if (wraps) { u = wrap(u, 0, 1); v = wrap(v, 0, 1); }
                    if (l.pattern == Pattern.CustomTiles) {
                        u = wrap((float(cx) + u) * float(max(abs(l.across), 1)), 0, 1);
                        v = wrap((float(cy) + v) * float(max(abs(l.down), 1)), 0, 1);
                        fields.push(l.custom(u, v));
                    } else {
                        fields.push(l.custom(u + float(cx), v + float(cy)));
                    }
                }
            }
        }
        // the order of Texture_Layer in texture_mod.odin
        for (float n : [float(int(l.pattern)), float(l.across), float(l.down), float(l.octaves), l.gain, l.width, l.soft, l.jitter,
                        l.warp, float(l.warp_across), float(l.seed), l.per_cell ? 1.0 : 0.0,
                        l.low, l.high, l.power, l.invert ? 1.0 : 0.0, float(l.steps), l.dither ? 1.0 : 0.0,
                        float(first), float(l.colors.len), float(int(l.blend)), l.amount, l.mask ? 1.0 : 0.0, l.height, float(field), l.bare ? 1.0 : 0.0, l.glow, l.dull,
                        l.shift_x, l.shift_y, l.angle, l.move_x, l.move_y, l.churn, l.pulse]) {
            numbers.push(n);
        }
    }
    return render(numbers, colors, fields, w, h, unit, cx, cy, wraps, r.relief, r.seed, maps, r.time);
}

// The size, two bytes each, and then the pixels
extern binary! read_file(binary file);
extern binary tilts(float[] heights, int w, int h, float step, float strength);
extern binary render(float[] layers, float[] colors, float[] fields, int w, int h, int unit, int cx, int cy, bool wraps, float relief, int seed, bool maps, float time);
`

@(private="file")
Texture_Pattern :: enum {
	Solid, Checker, Stripes, Waves, Ramp, Radial, Conic, Xor, Plasma,
	Bricks, Tiles, Hexagons, Dots, Rings, Cells, Cracks, Truchet, Circuit,
	Noise, Ridged, Billow, Grain, Custom,
	ValueNoise, VoronoiF1, VoronoiF2, VoronoiGap, VoronoiFacet,
	TriangleWave, UnevenBricks, UnevenBricks2, UnevenBricks3,
	SkewedBricks, SkewedUnevenBricks, ArcPavement, Cairo, CustomTiles,
	Weave, RandomWeave, DiagonalWeave, Mesh, Fibers, Runes, IChing, Scratches, Beehive,
}

@(private="file")
Texture_Blend :: enum { Mix, Multiply, Screen, Add, Overlay, Alpha }

@(private="file")
TEXTURE_NUMBERS :: 35

@(private="file")
Texture_Layer :: struct {
	pattern:              Texture_Pattern,
	across, down:         i64,
	octaves:              int,
	gain, width, soft:    f32,
	jitter, warp:         f32,
	warp_across, warp_down: i64,
	seed:                 u64,
	per_cell:             bool,
	low, high, power:     f32,
	invert:               bool,
	steps:                int,
	dither:               bool,
	colors:               [][3]f32,
	blend:                Texture_Blend,
	amount:               f32,
	mask:                 bool,
	height:               f32,
	bare:                 bool,
	glow, dull:           f32,
	shift_x, shift_y:     f32,
	angle, cos_a, sin_a:  f32,
	turn:                 f32,    // how far its random parts have gone round, 0..1
	cos_t, sin_t:         f32,
	dirs:                 Directions,
	field:                []f64, // Custom: one value for each pixel, with a border
}

// A place on one axis of a grid. The cell counts from the start of the plane.
@(private="file")
Place :: struct { cell: i64, at: f32 }

@(private="file")
place :: #force_inline proc(cell: i64, at: f32) -> Place {
	f := math.floor(at)
	return {cell + i64(f), at - f}
}

@(private="file")
texture_hash :: #force_inline proc(x, y: i64, seed: u64) -> u64 {
	h := u64(x) * 0x9e3779b97f4a7c15 ~ u64(y) * 0xc2b2ae3d27d4eb4f ~ seed
	h = (h ~ (h >> 32)) * 0xd6e8feb86659fd93
	h = (h ~ (h >> 32)) * 0xd6e8feb86659fd93
	return h ~ (h >> 32)
}

@(private="file")
unit_of :: #force_inline proc(h: u64) -> f32 { return f32(h >> 40) * (1.0 / 16777216.0) }

// The number of a cell, on a tile (period > 0) the one it repeats
@(private="file")
wrapped :: #force_inline proc(cell, period: i64) -> i64 {
	if period <= 0 do return cell
	return cell %% period
}

// What a random value has become when its layer churns: it goes up and down
// between 0 and 1. Half of them start upwards, so there are as many high ones at
// any time.
@(private="file")
random_value :: #force_inline proc(l: ^Texture_Layer, x, y, px, py: i64) -> f32 {
	h := texture_hash(wrapped(x, px), wrapped(y, py), l.seed ~ 0x3c6ef372)
	r := unit_of(h)
	if l.turn == 0 do return r
	p := (r if h & 1 == 0 else 2 - r) + 2 * l.turn
	if p >= 2 do p -= 2
	return p if p < 1 else 2 - p
}

// The same for the place of something in its cell, smooth where it turns back.
@(private="file")
random_place :: #force_inline proc(l: ^Texture_Layer, h: u64) -> [2]f32 {
	r := [2]f32{unit_of(h), unit_of(h << 24)}
	if l.turn == 0 do return r
	c := 1 - 2 * r
	s := [2]f32{math.sqrt(max(1 - c.x * c.x, 0)), math.sqrt(max(1 - c.y * c.y, 0))}
	if h & 1 == 0 do s.x = -s.x
	if h & 2 == 0 do s.y = -s.y
	return 0.5 - 0.5 * (c * l.cos_t - s * l.sin_t)
}

// The slopes that noise chooses from: eight directions of nearly the same
// length, and for each of them four ways to turn when the layer churns.
@(private="file")
Directions :: [32][2]f32

@(private="file")
noise_directions :: proc(turn: f32) -> (out: Directions) {
	dirs := [8][2]f32{{1, 0}, {-1, 0}, {0, 1}, {0, -1}, {0.7071, 0.7071}, {-0.7071, 0.7071}, {0.7071, -0.7071}, {-0.7071, -0.7071}}
	// not all alike, or after half a turn everything would be upside down
	ways := [4]f32{1, -1, 1, 2}
	for &d, i in out {
		d = dirs[i / 4]
		if turn == 0 do continue
		s, c := math.sincos(turn * ways[i % 4] * math.TAU)
		d = {d.x * c - d.y * s, d.x * s + d.y * c}
	}
	return
}

// Gradient noise, about -1..1
@(private="file")
lattice_noise :: proc(dirs: ^Directions, x, y: Place, px, py: i64, seed: u64) -> f32 {
	corner :: #force_inline proc(dirs: ^Directions, cx, cy: i64, dx, dy: f32, seed: u64) -> f32 {
		d := dirs[texture_hash(cx, cy, seed) >> 59]
		return d.x * dx + d.y * dy
	}
	x0, x1 := wrapped(x.cell, px), wrapped(x.cell + 1, px)
	y0, y1 := wrapped(y.cell, py), wrapped(y.cell + 1, py)
	u := x.at * x.at * x.at * (x.at * (x.at * 6 - 15) + 10)
	v := y.at * y.at * y.at * (y.at * (y.at * 6 - 15) + 10)
	a := math.lerp(corner(dirs, x0, y0, x.at, y.at, seed), corner(dirs, x1, y0, x.at - 1, y.at, seed), u)
	b := math.lerp(corner(dirs, x0, y1, x.at, y.at - 1, seed), corner(dirs, x1, y1, x.at - 1, y.at - 1, seed), u)
	return math.lerp(a, b, v) * 1.5
}

// Levels of detail, each twice as fine: whole cells again, so it still tiles.
@(private="file")
fractal :: proc(dirs: ^Directions, pattern: Texture_Pattern, x, y: Place, px, py: i64, octaves: int, gain: f32, seed: u64) -> f32 {
	x, y, px, py, seed := x, y, px, py, seed
	sum, strength, total: f32 = 0, 1, 0
	for _ in 0 ..< octaves {
		n := lattice_noise(dirs, x, y, px, py, seed)
		#partial switch pattern {
		case .Ridged: n = 1 - min(abs(n) * 1.6, 1); n *= n
		case .Billow: n = min(abs(n) * 1.6, 1)
		}
		sum += n * strength
		total += strength
		strength *= gain
		x = place(x.cell * 2, x.at * 2)
		y = place(y.cell * 2, y.at * 2)
		px *= 2; py *= 2
		seed = seed * 0x9e3779b97f4a7c15 + 0x7f4a7c15
	}
	sum /= total
	#partial switch pattern {
	case .Ridged, .Billow: return clamp(sum, 0, 1)
	}
	return clamp(0.5 + sum * 0.75, 0, 1)
}

// 0 outside of an edge and 1 `soft` inside of it. Never sharper than a pixel.
@(private="file")
edge :: #force_inline proc(d, soft, pixel: f32) -> f32 {
	s := max(soft, pixel)
	return clamp((d + pixel * 0.5) / s, 0, 1)
}

@(private="file")
or_default :: #force_inline proc(v, d: $T) -> T { return d if v == 0 else v }

// The value of a layer, before levels, at a place given in tiles: (cx, cy) whole
// ones and u, v on top.
@(private="file")
texture_segment_distance :: #force_inline proc(x, y, ax, ay, bx, by: f32) -> f32 {
	dx, dy := bx - ax, by - ay
	t := clamp(((x - ax) * dx + (y - ay) * dy) / max(dx * dx + dy * dy, 1e-6), 0, 1)
	return math.hypot(x - (ax + dx * t), y - (ay + dy * t))
}

@(private="file")
texture_value :: proc(l: ^Texture_Layer, cx, cy: i64, u, v: f32, unit: f32, wraps: bool) -> f32 {
	u, v := u, v
	if l.angle != 0 {
		du := u - 0.5
		dv := v - 0.5
		u = 0.5 + du * l.cos_a - dv * l.sin_a
		v = 0.5 + du * l.sin_a + dv * l.cos_a
	}
	px := abs(l.across) if wraps else 0
	py := abs(l.down) if wraps else 0
	x := place(cx * l.across, u * f32(l.across) + l.shift_x)
	y := place(cy * l.down, v * f32(l.down) + l.shift_y)

	bend: [2]f32
	if l.warp != 0 {
		wpx := l.warp_across if wraps else 0
		wpy := l.warp_down if wraps else 0
		wx := place(cx * l.warp_across, u * f32(l.warp_across))
		wy := place(cy * l.warp_down, v * f32(l.warp_down))
		bend.x = (fractal(&l.dirs, .Noise, wx, wy, wpx, wpy, 3, 0.5, l.seed ~ 0x51ed270b) - 0.5) * 2 * l.warp
		bend.y = (fractal(&l.dirs, .Noise, wx, wy, wpx, wpy, 3, 0.5, l.seed ~ 0x2545f491) - 0.5) * 2 * l.warp
		x = place(x.cell, x.at + bend.x)
		y = place(y.cell, y.at + bend.y)
	}

	// distances are in rows, also where cells aren't square
	aspect := f32(abs(l.down)) / f32(abs(l.across)) if l.across != 0 else 1
	pixel := f32(max(abs(l.down), 1)) / unit

	switch l.pattern {
	case .Solid:
		return 1
	case .Noise, .Ridged, .Billow:
		return fractal(&l.dirs, l.pattern, x, y, px, py, l.octaves, l.gain, l.seed)
	case .ValueNoise:
		u := x.at * x.at * (3 - 2 * x.at)
		v := y.at * y.at * (3 - 2 * y.at)
		a := math.lerp(random_value(l, x.cell, y.cell, px, py), random_value(l, x.cell + 1, y.cell, px, py), u)
		b := math.lerp(random_value(l, x.cell, y.cell + 1, px, py), random_value(l, x.cell + 1, y.cell + 1, px, py), u)
		return math.lerp(a, b, v)
	case .VoronoiF1, .VoronoiF2, .VoronoiGap, .VoronoiFacet:
		first, second := f32(1e9), f32(1e9)
		nearest: [2]f32
		bx, by: i64
		// Two rings suffice for the two closest points even at maximum jitter.
		for j in i64(-2) ..= 2 {
			for i in i64(-2) ..= 2 {
				h := texture_hash(wrapped(x.cell + i, px), wrapped(y.cell + j, py), l.seed)
				m := 0.5 + (random_place(l, h) - 0.5) * l.jitter
				d := [2]f32{f32(i) + m.x - x.at, f32(j) + m.y - y.at}
				q := d.x * d.x + d.y * d.y
				if q < first {
					second = first
					first = q
					nearest = d
					bx, by = i, j
				} else if q < second {
					second = q
				}
			}
		}
		if l.per_cell do return random_value(l, x.cell + bx, y.cell + by, px, py)
		f1, f2 := math.sqrt(first), math.sqrt(second)
		#partial switch l.pattern {
		case .VoronoiF1: return clamp(f1, 0, 1)
		case .VoronoiF2: return clamp(f2 * 0.5, 0, 1)
		case .VoronoiGap: return clamp(f2 - f1, 0, 1)
		case .VoronoiFacet: return clamp(1 - max(abs(nearest.x), abs(nearest.y)), 0, 1)
		}
		return 0
	case .Grain:
		return random_value(l, x.cell, y.cell, px, py)
	case .Checker:
		if l.per_cell do return random_value(l, x.cell, y.cell, px, py)
		// a product of soft edges keeps the lines between squares a pixel wide
		wave :: #force_inline proc(p: Place, pixel: f32) -> f32 {
			d := min(p.at, 1 - p.at)
			s := clamp(d / max(pixel, 1e-6) + 0.5, 0, 1) * 2 - 1
			return s if p.cell % 2 == 0 else -s
		}
		return 0.5 + 0.5 * wave(x, f32(abs(l.across)) / unit) * wave(y, pixel)
	case .Stripes, .Waves, .Ramp, .TriangleWave:
		// how far along the direction the stripes follow each other
		p := place(cx * l.across + cy * l.down, u * f32(l.across) + v * f32(l.down) + l.shift_x + l.shift_y + bend.x)
		if l.per_cell {
			period := math.gcd(abs(l.across), abs(l.down)) if wraps else 0
			return random_value(l, p.cell, 0, period, 0)
		}
		#partial switch l.pattern {
		case .Waves: return 0.5 + 0.5 * math.sin(p.at * math.TAU)
		case .Ramp:  return p.at
		case .TriangleWave: return 1 - abs(2 * p.at - 1)
		}
		wide := or_default(l.width, 0.5)
		if wide >= 1 do return 1
		thin := math.sqrt(f32(l.across * l.across + l.down * l.down)) / unit
		d := wide / 2 - abs(p.at - 0.5)
		return edge(d, l.soft, thin)
	case .Radial:
		d := math.sqrt((x.at - 0.5) * (x.at - 0.5) + (y.at - 0.5) * (y.at - 0.5))
		return clamp(1 - d * 2, 0, 1)
	case .Conic:
		v := clamp(math.atan2(y.at - 0.5, x.at - 0.5) / math.TAU + 0.5, 0, 1)
		return v if l.turn == 0 else v + l.turn - math.floor(v + l.turn)
	case .Xor:
		return f32((int(x.at * 256) ~ int(y.at * 256)) & 255) / 255
	case .Plasma:
		a, b := x.at * math.TAU, y.at * math.TAU
		t := l.turn * math.TAU
		s := math.sin(a + t) + math.sin(b * 2 + 1 - t) + math.sin(a + b + 2 + t) + math.sin(a * 2 - t + 1.5 * math.sin(b + t))
		return 0.5 + s / 8
	case .Tiles, .Bricks, .UnevenBricks, .UnevenBricks2, .UnevenBricks3, .SkewedBricks, .SkewedUnevenBricks:
		if l.pattern != .Tiles {
			offset := f32(0)
			if l.pattern == .Bricks || l.pattern == .UnevenBricks || l.pattern == .UnevenBricks2 || l.pattern == .UnevenBricks3 {
				offset = 0.5 if y.cell %% 2 != 0 else 0
			}
			if l.pattern == .UnevenBricks || l.pattern == .UnevenBricks2 || l.pattern == .UnevenBricks3 || l.pattern == .SkewedUnevenBricks {
				h := texture_hash(0, wrapped(y.cell, py), l.seed)
				variation := unit_of(h) - 0.5
				scale := f32(1)
				if l.pattern == .UnevenBricks2 do scale = 2
				if l.pattern == .UnevenBricks3 do scale = 3
				offset += variation * 0.25 * scale
			}
			if l.pattern == .SkewedBricks || l.pattern == .SkewedUnevenBricks {
				offset += f32(y.cell %% 4) * 0.25
			}
			x = place(x.cell, x.at + offset)
		}
		if l.per_cell do return random_value(l, x.cell, y.cell, px, py)
		d := min(min(x.at, 1 - x.at) * aspect, min(y.at, 1 - y.at)) - or_default(l.width, 0.1) / 2
		return edge(d, l.soft, pixel)
	case .ArcPavement:
		if l.per_cell do return random_value(l, x.cell, y.cell, px, py)
		h := texture_hash(wrapped(x.cell, px), wrapped(y.cell, py), l.seed)
		ax, ay := x.at, y.at
		if h & 1 != 0 { ax = 1 - ax }
		if h & 2 != 0 { ay = 1 - ay }
		d := abs(math.hypot(ax, ay) - 0.72)
		return edge(or_default(l.width, 0.12) / 2 - d, l.soft, pixel)
	case .Cairo:
		if l.per_cell do return random_value(l, x.cell, y.cell, px, py)
		d1, d2 := abs(x.at - y.at), abs(x.at + y.at - 1)
		d := min(d1, d2) * 0.707
		return edge(or_default(l.width, 0.12) / 2 - d, l.soft, pixel)
	case .Weave, .RandomWeave, .DiagonalWeave, .Mesh:
		if l.per_cell do return random_value(l, x.cell, y.cell, px, py)
		wide := or_default(l.width, 0.14)
		if l.pattern == .DiagonalWeave {
			d1 := abs((x.at + y.at) - 1) * 0.707
			d2 := abs(x.at - y.at) * 0.707
			return max(edge(wide / 2 - d1, l.soft, pixel), edge(wide / 2 - d2, l.soft, pixel))
		}
		horizontal := edge(wide / 2 - abs(y.at - 0.5), l.soft, pixel)
		vertical := edge(wide / 2 - abs(x.at - 0.5), l.soft, pixel)
		if l.pattern == .Mesh do return max(horizontal, vertical)
		over := (x.cell + y.cell) & 1 == 0
		if l.pattern == .RandomWeave {
			over = texture_hash(wrapped(x.cell, px), wrapped(y.cell, py), l.seed) & 1 == 0
		}
		crossing := edge(wide / 2 - min(abs(x.at - 0.5), abs(y.at - 0.5)), l.soft, pixel)
		if over do return max(horizontal, vertical * (1 - crossing))
		return max(vertical, horizontal * (1 - crossing))
	case .Fibers, .Scratches, .Runes, .IChing:
		if l.per_cell do return random_value(l, x.cell, y.cell, px, py)
		h := texture_hash(wrapped(x.cell, px), wrapped(y.cell, py), l.seed)
		wide := or_default(l.width, 0.08)
		if l.pattern == .Fibers {
			m := 0.5 + (unit_of(h) - 0.5) * l.jitter
			bend := math.sin(y.at * math.TAU + unit_of(h << 24) * math.TAU) * 0.08
			return edge(wide / 2 - abs(x.at - m - bend), l.soft, pixel)
		}
		if l.pattern == .Scratches {
			ax, ay := unit_of(h) * 0.7 + 0.15, unit_of(h << 24) * 0.7 + 0.15
			bx, by := unit_of(h >> 11) * 0.7 + 0.15, unit_of(h >> 37) * 0.7 + 0.15
			return edge(wide / 2 - texture_segment_distance(x.at, y.at, ax, ay, bx, by), l.soft, pixel)
		}
		value := f32(0)
		if l.pattern == .IChing {
			for row in 0 ..< 3 {
				yy := 0.2 + f32(row) * 0.3
				bit := (texture_hash(wrapped(x.cell, px), wrapped(y.cell, py), l.seed ~ u64(row)) >> u64(row)) & 1
				if bit == 0 {
					d := texture_segment_distance(x.at, y.at, 0.22, yy, 0.78, yy)
					value = max(value, edge(wide / 2 - d, l.soft, pixel))
				} else {
					for side in 0 ..< 2 {
						ax := 0.22 + f32(side) * 0.34
						d := texture_segment_distance(x.at, y.at, ax, yy, ax + 0.22, yy)
						value = max(value, edge(wide / 2 - d, l.soft, pixel))
					}
				}
			}
			return value
		}
		segments := [7][4]f32{
			{0.25, 0.2, 0.75, 0.2}, {0.25, 0.5, 0.75, 0.5}, {0.25, 0.8, 0.75, 0.8},
			{0.25, 0.2, 0.25, 0.8}, {0.75, 0.2, 0.75, 0.8},
			{0.25, 0.2, 0.75, 0.8}, {0.75, 0.2, 0.25, 0.8},
		}
		mask := u32(h)
		for i in 0 ..< len(segments) {
			if mask & (1 << u32(i)) != 0 {
				s := segments[i]
				d := texture_segment_distance(x.at, y.at, s[0], s[1], s[2], s[3])
				value = max(value, edge(wide / 2 - d, l.soft, pixel))
			}
		}
		return value
	case .Dots:
		if l.per_cell do return random_value(l, x.cell, y.cell, px, py)
		wide := or_default(l.width, 0.5)
		h := texture_hash(wrapped(x.cell, px), wrapped(y.cell, py), l.seed)
		room := max(1 - wide, 0) * l.jitter
		m := 0.5 + (random_place(l, h) - 0.5) * room
		d := math.sqrt((x.at - m.x) * (x.at - m.x) * aspect * aspect + (y.at - m.y) * (y.at - m.y))
		return edge(wide / 2 - d, l.soft, pixel)
	case .Rings:
		if l.per_cell do return random_value(l, x.cell, y.cell, px, py)
		h := texture_hash(wrapped(x.cell, px), wrapped(y.cell, py), l.seed)
		room := 0.35 * l.jitter
		m := 0.5 + (random_place(l, h) - 0.5) * room
		d := math.sqrt((x.at - m.x) * (x.at - m.x) * aspect * aspect + (y.at - m.y) * (y.at - m.y))
		bound := 0.5 - room * 0.5
		if d > bound + max(l.soft, pixel) do return 0
		rings := f32(l.octaves)
		wide := or_default(l.width, 0.5)
		phase := (d / max(bound, 1e-4)) * rings - l.turn // they run outwards
		frac := phase - math.floor(phase)
		ring_v := edge(wide / 2 - abs(frac - 0.5), l.soft, pixel * rings * 2)
		return ring_v * edge(bound - d, max(l.soft * 0.25, pixel), pixel)
	case .Hexagons, .Cells, .Cracks, .Beehive:
		// the nearest middle; hexagons are the cells of middles in rows set off by half
		middle :: #force_inline proc(l: ^Texture_Layer, cx, cy, px, py: i64) -> [2]f32 {
			if l.pattern == .Hexagons || l.pattern == .Beehive do return {0.5 if cy %% 2 == 0 else 1, 0.5}
			h := texture_hash(wrapped(cx, px), wrapped(cy, py), l.seed)
			return 0.5 + (random_place(l, h) - 0.5) * l.jitter
		}
		best := f32(1e9)
		bx, by: i64
		to: [2]f32
		for j in i64(-1) ..= 1 {
			for i in i64(-1) ..= 1 {
				m := middle(l, x.cell + i, y.cell + j, px, py)
				d := [2]f32{(f32(i) + m.x - x.at) * aspect, f32(j) + m.y - y.at}
				q := d.x * d.x + d.y * d.y
				if q < best { best = q; bx = i; by = j; to = d }
			}
		}
		if l.per_cell do return random_value(l, x.cell + bx, y.cell + by, px, py)
		if l.pattern == .Beehive {
			hx, hy := abs(to.x), abs(to.y)
			d := max(hx * 0.8660254 + hy * 0.5, hy)
			return edge(or_default(l.width, 0.12) / 2 - abs(d - 0.5), l.soft, pixel)
		}
		if l.pattern == .Cells do return clamp(1 - math.sqrt(best), 0, 1)
		// the nearest border: halfway to another middle
		border := f32(1e9)
		for j in by - 2 ..= by + 2 {
			for i in bx - 2 ..= bx + 2 {
				if i == bx && j == by do continue
				m := middle(l, x.cell + i, y.cell + j, px, py)
				d := [2]f32{(f32(i) + m.x - x.at) * aspect, f32(j) + m.y - y.at}
				n := d - to
				len := math.sqrt(n.x * n.x + n.y * n.y)
				if len < 1e-5 do continue
				border = min(border, ((d.x + to.x) * n.x + (d.y + to.y) * n.y) / (2 * len))
			}
		}
		inside := edge(border - or_default(l.width, 0.06) / 2, l.soft, pixel)
		return 1 - inside if l.pattern == .Cracks else inside
	case .Truchet:
		h := texture_hash(wrapped(x.cell, px), wrapped(y.cell, py), l.seed)
		a := x.at if h & 1 == 0 else 1 - x.at
		r1 := math.sqrt(a * a + y.at * y.at)
		r2 := math.sqrt((1 - a) * (1 - a) + (1 - y.at) * (1 - y.at))
		d := min(abs(r1 - 0.5), abs(r2 - 0.5))
		return edge(or_default(l.width, 0.15) / 2 - d, l.soft, pixel)
	case .Circuit:
		// a line crosses each side of a cell or not: both cells ask the same side
		on :: #force_inline proc(cx, cy, px, py: i64, side: u64, l: ^Texture_Layer) -> bool {
			return unit_of(texture_hash(wrapped(cx, px), wrapped(cy, py), l.seed ~ side)) < l.jitter
		}
		arms := [4]bool{
			on(x.cell, y.cell, px, py, 1, l), on(x.cell - 1, y.cell, px, py, 1, l),
			on(x.cell, y.cell, px, py, 2, l), on(x.cell, y.cell - 1, px, py, 2, l),
		}
		p := [2]f32{x.at - 0.5, y.at - 0.5}
		d := f32(1e9)
		count := 0
		if arms[0] { count += 1; d = min(d, math.hypot(min(p.x, 0), p.y)) }
		if arms[1] { count += 1; d = min(d, math.hypot(max(p.x, 0), p.y)) }
		if arms[2] { count += 1; d = min(d, math.hypot(p.x, min(p.y, 0))) }
		if arms[3] { count += 1; d = min(d, math.hypot(p.x, max(p.y, 0))) }
		wide := or_default(l.width, 0.12)
		if count == 0 do return 0
		// a line that ends has a pad with a hole
		r := math.hypot(p.x, p.y)
		if count == 1 {
			if r < wide * 0.7 do return 1 - edge(wide * 0.7 - r, 0, pixel)
			d = min(d, r - wide)
		}
		return edge(wide / 2 - d, l.soft, pixel)
	case .Custom, .CustomTiles:
		return 0 // read from the field instead
	}
	return 0
}

@(private="file")
texture_shape :: proc(l: ^Texture_Layer, v: f32, x, y: i64) -> f32 {
	v := v
	if l.low != 0 || l.high != 0 {
		span := l.high - l.low
		v = clamp((v - l.low) / span, 0, 1) if span != 0 else (1 if v >= l.low else 0)
	}
	if l.power != 1 do v = math.pow(max(v, 0), l.power)
	if l.invert do v = 1 - v
	if l.steps > 1 {
		@(static, rodata) bayer := [16]f32{0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5}
		n := f32(l.steps)
		if l.dither {
			v = v * (n - 1) + (bayer[(y & 3) * 4 + (x & 3)] + 0.5) / 16
			v = math.floor(v) / (n - 1)
		} else {
			v = math.floor(v * n) / (n - 1)
		}
	}
	return clamp(v, 0, 1)
}

@(private="file")
texture_ramp :: #force_inline proc(colors: [][3]f32, v: f32) -> [3]f32 {
	switch len(colors) {
	case 0: return {v, v, v}
	case 1: return colors[0]
	}
	s := v * f32(len(colors) - 1)
	i := min(int(s), len(colors) - 2)
	t := s - f32(i)
	return colors[i] * (1 - t) + colors[i + 1] * t
}

@(private="file")
texture_blend :: #force_inline proc(mode: Texture_Blend, under, over: [3]f32) -> [3]f32 {
	switch mode {
	case .Mix, .Alpha: return over
	case .Multiply:    return under * over
	case .Screen:      return 1 - (1 - under) * (1 - over)
	case .Add:         return under + over
	case .Overlay:
		r: [3]f32
		for i in 0 ..< 3 do r[i] = 2 * under[i] * over[i] if under[i] < 0.5 else 1 - 2 * (1 - under[i]) * (1 - over[i])
		return r
	}
	return over
}

// A picture being painted. Rows don't depend on each other, so threads take
// them one by one; none of them touches the VM.
@(private="file")
Texture_Job :: struct {
	layers:      []Texture_Layer,
	heights:     []f32,
	painted:     [][4]f32,
	shining:     [][4]f32, // for maps, or nil: the glow, and how shiny it is
	w, h, unit:  int,
	border, row: int,
	cx, cy:      i64,
	wraps:       bool,
	next:        int, // the row to paint next, atomic
}

@(private="file")
texture_paint :: proc(job: ^Texture_Job) {
	threads: [7]^thread.Thread
	// starting threads takes longer than painting a small picture
	if job.w * job.h * len(job.layers) >= 32 * 1024 {
		for &t in threads[:clamp(os.get_processor_core_count() - 1, 0, len(threads))] {
			t = thread.create_and_start_with_poly_data(job, texture_paint_rows)
		}
	}
	texture_paint_rows(job)
	for t in threads do if t != nil {
		thread.join(t)
		thread.destroy(t)
	}
}

@(private="file")
texture_paint_rows :: proc(job: ^Texture_Job) {
	layers, heights, painted, shining := job.layers, job.heights, job.painted, job.shining
	w, h, unit, border, row := job.w, job.h, job.unit, job.border, job.row
	cx, cy, wraps := job.cx, job.cy, job.wraps
	for {
		y := sync.atomic_add(&job.next, 1)
		if y >= h + border do return
		v := (f32(y) + 0.5) / f32(unit)
		for x in -border ..< w + border {
			u := (f32(x) + 0.5) / f32(unit)
			color := [4]f32{0, 0, 0, 1}
			glow := [4]f32{0, 0, 0, 1}
			height, shown: f32 = 0, 1
			for &l in layers {
				value: f32
				if l.field != nil {
					value = f32(l.field[(y + 1) * row + x + 1])
				} else {
					value = texture_value(&l, cx, cy, u, v, f32(unit), wraps)
				}
				value = texture_shape(&l, value, cx * i64(unit) + i64(x), cy * i64(unit) + i64(y))
				if l.mask {
					shown *= 1 - (1 - value) * l.amount
					continue
				}
				strength := shown * l.amount
				height += l.height * value * shown
				if l.dull != 0 do glow.a = clamp(glow.a - l.dull * value * shown, 0, 1)
				shown = 1
				if l.bare do continue
				if l.blend == .Alpha {
					color.a = math.lerp(color.a, value, strength)
					continue
				}
				if len(l.colors) == 1 do strength *= value
				ramp := texture_ramp(l.colors, value)
				if shining != nil {
					if l.blend == .Mix do glow.rgb *= 1 - strength // covered
					glow.rgb += ramp * strength * l.glow
				}
				over := texture_blend(l.blend, color.rgb, ramp)
				color.rgb = color.rgb * (1 - strength) + over * strength
			}
			if border > 0 do heights[(y + 1) * row + x + 1] = height
			if x >= 0 && x < w && y >= 0 && y < h {
				painted[y * w + x] = color
				if shining != nil do shining[y * w + x] = glow
			}
		}
	}
}

// The normal and the glow of a pixel, in the second and third picture of `out`.
@(private="file")
texture_maps :: proc(job: ^Texture_Job, out: []u8, x, y: int, relief: f32) {
	n := [3]f32{0, 0, 1}
	if job.border > 0 {
		// as steep as the painted relief looks
		at := (y + 1) * job.row + x + 1
		n.x = -(job.heights[at + 1] - job.heights[at - 1])
		n.y = job.heights[at + job.row] - job.heights[at - job.row] // y goes up in the map
		n.xy *= f32(job.unit) * relief / 24
		n /= math.sqrt(n.x * n.x + n.y * n.y + 1)
	}
	s := job.shining[y * job.w + x]
	size := job.w * job.h
	normal, glow := out[(size + y * job.w + x) * 4:][:4], out[(size * 2 + y * job.w + x) * 4:][:4]
	for k in 0 ..< 3 {
		normal[k] = u8(clamp(n[k] * 0.5 + 0.5, 0, 1) * 255 + 0.5)
		glow[k] = u8(clamp(s[k], 0, 1) * 255 + 0.5)
	}
	normal[3], glow[3] = u8(s.a * 255 + 0.5), 255
}

// Moves a layer to its place at a time of the loop. At 0 and 1 all is as if
// it didn't move, on tiles bit for bit.
@(private="file")
texture_move :: proc(l: ^Texture_Layer, move_x, move_y, churn, pulse, time: f32) {
	time := time - math.floor(time)
	l.turn, l.cos_t, l.sin_t = 0, 1, 0
	if time != 0 {
		step_x, step_y := texture_steps(l)
		l.shift_x += whole_steps(move_x, step_x) * time
		l.shift_y += whole_steps(move_y, step_y) * time
		l.turn = whole_steps(churn, 1) * time
		l.turn -= math.floor(l.turn)
		l.sin_t, l.cos_t = math.sincos(l.turn * math.TAU)
		l.glow *= 1 - clamp(pulse, 0, 1) * (0.5 - 0.5 * math.cos(time * math.TAU))
	}
	l.dirs = noise_directions(l.turn)
}

// After how many cells a pattern on a tile is the same again
@(private="file")
texture_steps :: proc(l: ^Texture_Layer) -> (x, y: f32) {
	random := l.per_cell
	#partial switch l.pattern {
	case .Noise, .Ridged, .Billow, .Grain, .Cells, .Cracks, .Truchet, .Circuit,
	     .ValueNoise, .VoronoiF1, .VoronoiF2, .VoronoiGap, .VoronoiFacet: random = true
	case .UnevenBricks, .UnevenBricks2, .UnevenBricks3, .SkewedUnevenBricks,
	     .ArcPavement, .RandomWeave, .Fibers, .Scratches, .Runes, .IChing: random = true
	case .Dots, .Rings: random ||= l.jitter != 0
	case .Stripes, .Waves, .Ramp, .TriangleWave:
		n := f32(math.gcd(abs(l.across), abs(l.down))) if random else 1
		return n, n
	}
	if random do return f32(l.across), f32(l.down)
	#partial switch l.pattern {
	case .Checker:                                      return 2, 2
	case .Bricks, .UnevenBricks, .UnevenBricks2, .UnevenBricks3,
	     .Hexagons, .Beehive:                            return 1, 2
	case .SkewedBricks, .SkewedUnevenBricks:             return 1, 4
	}
	return 1, 1
}

// To the nearest number of steps, but what moves goes at least one.
@(private="file")
whole_steps :: proc(v, step: f32) -> f32 {
	if v == 0 do return 0
	n := math.round(v / step)
	if n == 0 do n = math.sign(v)
	return n * step
}

@(private)
register_texture :: proc(vm: ^VM) {
	vm_add_module(vm, "loki:texture", TEXTURE_MODULE)

	vm_bind(vm, "texture.read_file", proc(vm: ^VM, a: []Value) -> Value {
		runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
		// A picture is large, so it isn't left to the temporary allocator
		allocator := runtime.heap_allocator()
		data := as_bytes(a[0])
		img: ^image.Image
		err: image.Error
		#partial switch image.which(data) {
		case .PNG:  img, err = png.load_from_bytes(data, {.alpha_add_if_missing}, allocator)
		case .JPEG: img, err = jpeg.load_from_bytes(data, {.alpha_add_if_missing}, allocator)
		case:
			return vm_fail(vm, .Invalid, "texture: only PNG and JPEG files can be read")
		}
		defer image.destroy(img, allocator)
		if err != nil || img == nil do return vm_fail(vm, .Invalid, "texture: the picture is damaged, or of a kind that can't be read (%v)", err)
		pixels := img.pixels[:]
		wide := img.depth / 8 // bytes for each of the four; with two the higher one is enough
		if img.channels != 4 || img.width > 65535 || img.height > 65535 || len(pixels) < img.width * img.height * 4 * wide {
			return vm_fail(vm, .Invalid, "texture: a picture of this kind can't be read")
		}
		out := make([]u8, 4 + img.width * img.height * 4, allocator)
		defer delete(out, allocator)
		out[0], out[1] = u8(img.width), u8(img.width >> 8)
		out[2], out[3] = u8(img.height), u8(img.height >> 8)
		if wide == 1 do copy(out[4:], pixels)
		else do for i in 0 ..< len(out) - 4 do out[4 + i] = u8((^u16)(raw_data(pixels[i * 2:]))^ >> 8)
		return vm_binary(vm, out)
	})

	vm_bind(vm, "texture.tilts", proc(vm: ^VM, a: []Value) -> Value {
		heights, w, h := floats(a[0]), int(a[1].i), int(a[2].i)
		step, strength := a[3].f, a[4].f
		if w < 2 || h < 2 || w > 16384 || h > 16384 || len(heights) != w * h {
			vm_raise(vm, "texture.relief: %d heights aren't %d x %d", len(heights), w, h)
			return {}
		}
		if !(step > 0) {
			vm_raise(vm, "texture.relief: the step has to be above 0")
			return {}
		}
		out := make([]u8, w * h * 4)
		defer delete(out)
		for y in 0 ..< h {
			up, down := max(y - 1, 0), min(y + 1, h - 1)
			for x in 0 ..< w {
				left, right := max(x - 1, 0), min(x + 1, w - 1)
				n := [3]f64{0, 0, 1}
				n.x = -(heights[y * w + right] - heights[y * w + left]) / (f64(right - left) * step) * strength
				n.y = (heights[down * w + x] - heights[up * w + x]) / (f64(down - up) * step) * strength // y goes up in the map
				n /= math.sqrt(n.x * n.x + n.y * n.y + 1)
				p := out[(y * w + x) * 4:][:4]
				for k in 0 ..< 3 do p[k] = u8(clamp(n[k] * 0.5 + 0.5, 0, 1) * 255 + 0.5)
				p[3] = 255
			}
		}
		return vm_binary(vm, out)
	})

	vm_bind(vm, "texture.render", proc(vm: ^VM, a: []Value) -> Value {
		numbers, colors, fields := floats(a[0]), floats(a[1]), floats(a[2])
		w, h, unit := int(a[3].i), int(a[4].i), int(a[5].i)
		cx, cy, wraps, relief, seed := a[6].i, a[7].i, a[8].b, f32(a[9].f), u64(a[10].i)
		maps, time := a[11].b, f32(a[12].f)
		if w < 1 || h < 1 || w > 16384 || h > 16384 || w * h > 64 * 1024 * 1024 {
			vm_raise(vm, "texture: a picture can't be %d x %d pixels", w, h)
			return {}
		}

		palette := make([][3]f32, len(colors), context.temp_allocator)
		for c, i in colors {
			n := int(c)
			palette[i] = {f32((n >> 16) & 255) / 255, f32((n >> 8) & 255) / 255, f32(n & 255) / 255}
		}
		row := w + 2
		layers := make([]Texture_Layer, len(numbers) / TEXTURE_NUMBERS, context.temp_allocator)
		for &l, i in layers {
			n := numbers[i * TEXTURE_NUMBERS:][:TEXTURE_NUMBERS]
			l.pattern = Texture_Pattern(clamp(int(n[0]), 0, len(Texture_Pattern) - 1))
			#partial switch l.pattern {
			case .Stripes, .Waves, .Ramp, .TriangleWave:
				l.across = clamp(i64(n[1]), -16384, 16384)
				l.down   = clamp(i64(n[2]), -16384, 16384)
				if l.across == 0 && l.down == 0 do l.across = 4 if l.pattern != .Ramp else 1
			case:
				l.across = clamp(i64(n[1]), 0, 16384)
				l.down   = clamp(i64(n[2]), 0, 16384)
				if l.across == 0 do l.across = 1 if l.pattern == .Xor || l.pattern == .Plasma else 4
				if l.down == 0 do l.down = l.across
			}
			// rows that are set off by half only meet after an even number
			if l.pattern == .Bricks || l.pattern == .UnevenBricks || l.pattern == .UnevenBricks2 ||
			   l.pattern == .UnevenBricks3 || l.pattern == .Hexagons || l.pattern == .Beehive {
				l.down += l.down & 1
			}
			if l.pattern == .SkewedBricks || l.pattern == .SkewedUnevenBricks {
				l.down = ((l.down + 3) / 4) * 4
			}
			if l.pattern == .Checker && !(n[11] != 0) { l.across += l.across & 1; l.down += l.down & 1 }
			l.octaves = clamp(int(or_default(n[3], 4)), 1, 12)
			l.gain = f32(or_default(n[4], 0.5))
			l.width, l.soft = f32(n[5]), max(f32(n[6]), 0)
			l.jitter = clamp(f32(n[7]), 0, 1)
			if l.jitter == 0 {
				#partial switch l.pattern {
				case .Cells, .Cracks, .VoronoiF1, .VoronoiF2, .VoronoiGap, .VoronoiFacet,
				     .UnevenBricks, .UnevenBricks2, .UnevenBricks3, .SkewedUnevenBricks,
				     .ArcPavement, .Fibers: l.jitter = 1
				case .Circuit:                 l.jitter = 0.5
				}
			}
			l.warp = f32(n[8])
			l.warp_across = clamp(i64(n[9]), 0, 16384)
			l.warp_down = l.warp_across
			if l.warp_across == 0 do l.warp_across, l.warp_down = max(abs(l.across), 1), max(abs(l.down), 1)
			l.seed = texture_hash(0, i64(n[10]), seed)
			#partial switch l.pattern {
			case .Noise, .Ridged, .Billow:
				// or noise on twice as many cells would be the same noise, only smaller
				l.seed = texture_hash(l.across, l.down, l.seed)
			}
			l.per_cell = n[11] != 0
			l.low, l.high = f32(n[12]), f32(n[13])
			if l.low != 0 && l.high == 0 do l.high = 1
			l.power = f32(or_default(n[14], 1))
			l.invert, l.steps, l.dither = n[15] != 0, clamp(int(n[16]), 0, 256), n[17] != 0
			l.colors = palette[int(n[18]):][:int(n[19])]
			l.blend = Texture_Blend(clamp(int(n[20]), 0, len(Texture_Blend) - 1))
			l.amount = clamp(f32(or_default(n[21], 1)), 0, 1)
			l.mask, l.height, l.bare = n[22] != 0, f32(n[23]), n[25] != 0
			l.glow, l.dull = f32(n[26]), f32(n[27])
			l.shift_x, l.shift_y = f32(n[28]), f32(n[29])
			l.angle = f32(n[30])
			if l.angle != 0 {
				rad := math.to_radians(l.angle)
				l.cos_a = math.cos(rad)
				l.sin_a = math.sin(rad)
			}
			texture_move(&l, f32(n[31]), f32(n[32]), f32(n[33]), f32(n[34]), time)
			if first := int(n[24]); (l.pattern == .Custom || l.pattern == .CustomTiles) && first >= 0 {
				l.field = fields[first:][:row * (h + 2)]
			}
		}

		heights: []f32 // with a pixel around the picture, so that chunks agree on their edges
		border := 0
		if relief != 0 {
			border = 1
			heights = make([]f32, row * (h + 2))
		}
		defer delete(heights)
		painted := make([][4]f32, w * h)
		defer delete(painted)
		shining: [][4]f32
		if maps do shining = make([][4]f32, w * h)
		defer delete(shining)

		job := Texture_Job{
			layers = layers, heights = heights, painted = painted, shining = shining,
			w = w, h = h, unit = unit, border = border, row = row,
			cx = cx, cy = cy, wraps = wraps, next = -border,
		}
		texture_paint(&job)

		out := make([]u8, w * h * 4 * (3 if maps else 1))
		defer delete(out)
		for y in 0 ..< h {
			for x in 0 ..< w {
				c := painted[y * w + x]
				if maps {
					texture_maps(&job, out, x, y, relief)
				} else if border > 0 {
					// the slope towards the light, the same at every size
					at := (y + 1) * row + x + 1
					s := (heights[at + 1] - heights[at - 1] + heights[at + row] - heights[at - row]) * f32(unit) * relief / 48
					s = s / (1 + abs(s))
					c.rgb *= 1 + s * 0.6
				}
				for k in 0 ..< 4 do out[(y * w + x) * 4 + k] = u8(clamp(c[k], 0, 1) * 255 + 0.5)
			}
		}
		return vm_binary(vm, out)
	})
}
