package loki

import "core:math"
import "core:slice"

// ---------------------------------------------------------------------------
// loki:stats - statistics of float[], and summaries that can be merged
// ---------------------------------------------------------------------------

STATS_MODULE :: `
// loki:stats - statistics of float[], and summaries that can be merged.
//
//     import "loki:stats";
//     float[] ms = try from requests as r |> select r.ms;
//     print(stats.mean(ms), stats.stddev(ms), stats.quantile(ms, 0.99));
//     print(stats.describe(ms));
//
//     stats.Summary day = stats.Summary{};    // grows, without keeping the values
//     for (float[] hour : hours) day.add_all(hour);
//     week.merge(day);                        // as good as having seen them all
//     print(week.mean, week.stddev(), week.quantile(0.99));
//
// variance and stddev are those of a sample (n - 1). NaN stands for a missing
// value and is left out of every statistic. Of no values at all, each is 0.

struct Described {
    int count;
    float mean;
    float stddev;
    float min;
    float q1;
    float median;
    float q3;
    float max;
}

struct Histogram {
    float[] edges;    // one more than there are counts
    int[] counts;     // counts[i]: edges[i] <= x < edges[i + 1]; the last bin has its end too
}

struct Line {
    float slope;
    float intercept;
    float r2;         // how much of y it explains, 0 to 1
    float at(float x) { return slope * x + intercept; }
}

// Of one float[]
extern float  sum(float[] xs);
extern float  mean(float[] xs);
extern float  variance(float[] xs);
extern float  stddev(float[] xs);
extern float  min(float[] xs);
extern float  max(float[] xs);
extern float  median(float[] xs);
extern float  quantile(float[] xs, float q);           // q: 0 to 1
extern float[] quantiles(float[] xs, float[] qs);      // sorts only once
extern Described describe(float[] xs);
extern Histogram histogram(float[] xs, int bins, float from_ = 0.0, float to = 0.0);   // from_ == to: min to max

// Of two, as long as each other
extern float  corr(float[] xs, float[] ys);            // Pearson's, -1 to 1
extern float  covariance(float[] xs, float[] ys);
extern Line   fit(float[] xs, float[] ys);             // the line closest to the points
extern float  dot(float[] xs, float[] ys);

// A new float[] as long as xs
extern float[] cumsum(float[] xs);
extern float[] diff(float[] xs);                       // to the value before; one shorter
extern float[] rolling_mean(float[] xs, int window);   // of the last ones; fewer at the start
extern float[] smooth(float[] xs, float alpha);        // exponential: alpha of the new, the rest of the old
extern float[] zscores(float[] xs);                    // (x - mean) / stddev
extern float[] scale(float[] xs, float by, float plus = 0.0);
extern float[] add(float[] xs, float[] ys);
extern float[] sub(float[] xs, float[] ys);
extern float[] mul(float[] xs, float[] ys);
extern float[] div(float[] xs, float[] ys);
extern float[] linspace(float from_, float to, int count);

// What is worth knowing about values that aren't kept. Any number of them can be
// merged, in any order: per hour, per file, per worker (it can be sent to and
// from a spawned function).
class Summary {
    int count;
    float min;
    float max;
    float mean;
    float m2;             // for variance()
    map[int]int bins;     // for quantile(): how many values, by size

    void add(float x) { add_all([x]); }
    void add_all(float[] xs) {
        float[] m = _moments(xs);
        _take(int(m[0]), m[1], m[2], m[3], m[4]);
        int[] b = _bins(xs);
        for (int i = 0; i < b.len; i += 2) bins[b[i]] = bins.get(b[i], 0) + b[i + 1];
    }
    void merge(Summary other) {
        map[int]int theirs = other == this ? clone(other.bins) : other.bins;
        _take(other.count, other.min, other.max, other.mean, other.m2);
        for (int k, int n : theirs) bins[k] = bins.get(k, 0) + n;
    }
    float sum() { return mean * count; }
    float variance() { return count > 1 ? m2 / (count - 1) : 0.0; }
    float stddev() { return sqrt(variance()); }

    // Within 1% of the right value.
    float quantile(float q) {
        int[] flat;
        for (int k, int n : bins) { flat.push(k); flat.push(n); }
        return clamp(_quantile(flat, q), min, max);
    }
    float median() { return quantile(0.5); }

    void _take(int n, float lo, float hi, float their_mean, float their_m2) {
        if (n == 0) return;
        min = count == 0 || lo < min ? lo : min;
        max = count == 0 || hi > max ? hi : max;
        float d = their_mean - mean;
        float all = float(count + n);
        m2 += their_m2 + d * d * count * n / all;
        mean += d * n / all;
        count += n;
    }
}

Summary summarize(float[] xs) {
    Summary s = Summary{};
    s.add_all(xs);
    return s;
}

extern float[] _moments(float[] xs);
extern int[]   _bins(float[] xs);
extern float   _quantile(int[] bins, float q);
`

// The script's float[] without its NaN. In the temp allocator.
@(private="file")
present :: proc(v: Value) -> []f64 {
	out := make([dynamic]f64, 0, slice_len(v), context.temp_allocator)
	for x in floats(v) do if x == x do append(&out, x)
	return out[:]
}

// A float[] as numbers, in the temp allocator.
@(private)
floats :: proc(v: Value) -> []f64 {
	n := slice_len(v)
	out := make([]f64, n, context.temp_allocator)
	for i in 0 ..< n do out[i] = as_float(slice_get(v, i))
	return out
}

@(private="file")
give :: proc(vm: ^VM, xs: []f64) -> Value {
	items := make([]Value, len(xs), context.temp_allocator)
	for x, i in xs do items[i] = val_float(x)
	return vm_new_slice(vm, "float", items)
}

@(private="file")
give_ints :: proc(vm: ^VM, xs: []i64) -> Value {
	items := make([]Value, len(xs), context.temp_allocator)
	for x, i in xs do items[i] = val_int(x)
	return vm_new_slice(vm, "int", items)
}

// Both of a pair have to be there.
@(private="file")
pairs :: proc(vm: ^VM, a: []Value, name: string) -> (xs, ys: []f64, ok: bool) {
	xs, ys = floats(a[0]), floats(a[1])
	if len(xs) != len(ys) {
		vm_raise(vm, "stats.%s: %d values against %d", name, len(xs), len(ys))
		return nil, nil, false
	}
	return xs, ys, true
}

@(private="file")
acc_of :: proc(xs: []f64) -> (acc: Stat_Acc) {
	for x in xs do stat_add(&acc, .Variance, x)
	return
}

@(private="file")
corr_of :: proc(xs, ys: []f64) -> (acc: Stat_Acc) {
	for x, i in xs do if x == x && ys[i] == ys[i] do stat_add(&acc, .Corr, x, ys[i])
	return
}

// Summary's bins (a DDSketch): each is 2% wide, so its middle is within 1% of
// everything in it. A bin's number is twice that of its size, plus one if negative.
@(private="file") BIN_GROWTH :: 1.01 / 0.99
@(private="file") BIN_ZERO   :: min(i64)

@(private="file")
bin_of :: proc(x: f64) -> i64 {
	if abs(x) < 1e-300 do return BIN_ZERO
	k := i64(math.ceil(math.ln(min(abs(x), max(f64))) / math.ln(f64(BIN_GROWTH))))
	return k * 2 + (1 if x < 0 else 0)
}

@(private="file")
bin_value :: proc(bin: i64) -> f64 {
	if bin == BIN_ZERO do return 0
	v := 2 * math.pow(f64(BIN_GROWTH), f64(bin >> 1)) / (BIN_GROWTH + 1)
	return -v if bin & 1 == 1 else v
}

@(private)
register_stats :: proc(vm: ^VM) {
	vm_add_module(vm, "loki:stats", STATS_MODULE)

	vm_bind(vm, "stats.sum", proc(vm: ^VM, a: []Value) -> Value {
		t: f64
		for x in present(a[0]) do t += x
		return val_float(t)
	})
	vm_bind(vm, "stats.mean", proc(vm: ^VM, a: []Value) -> Value {
		return val_float(acc_of(present(a[0])).mean)
	})
	vm_bind(vm, "stats.variance", proc(vm: ^VM, a: []Value) -> Value {
		acc := acc_of(present(a[0]))
		return val_float(stat_result(&acc, .Variance))
	})
	vm_bind(vm, "stats.stddev", proc(vm: ^VM, a: []Value) -> Value {
		acc := acc_of(present(a[0]))
		return val_float(stat_result(&acc, .Stddev))
	})
	vm_bind(vm, "stats.min", proc(vm: ^VM, a: []Value) -> Value {
		xs := present(a[0])
		return val_float(slice.min(xs) if len(xs) > 0 else 0)
	})
	vm_bind(vm, "stats.max", proc(vm: ^VM, a: []Value) -> Value {
		xs := present(a[0])
		return val_float(slice.max(xs) if len(xs) > 0 else 0)
	})
	vm_bind(vm, "stats.median", proc(vm: ^VM, a: []Value) -> Value {
		xs := present(a[0])
		slice.sort(xs)
		return val_float(quantile_of(xs, 0.5))
	})
	vm_bind(vm, "stats.quantile", proc(vm: ^VM, a: []Value) -> Value {
		xs := present(a[0])
		slice.sort(xs)
		return val_float(quantile_of(xs, a[1].f))
	})
	vm_bind(vm, "stats.quantiles", proc(vm: ^VM, a: []Value) -> Value {
		xs, qs := present(a[0]), floats(a[1])
		slice.sort(xs)
		for &q in qs do q = quantile_of(xs, q)
		return give(vm, qs)
	})
	vm_bind(vm, "stats.describe", proc(vm: ^VM, a: []Value) -> Value {
		xs := present(a[0])
		acc := acc_of(xs)
		slice.sort(xs)
		out := vm_new_struct(vm, "stats.Described")
		struct_set(out, "count", val_int(i64(len(xs))))
		struct_set(out, "mean", val_float(acc.mean))
		struct_set(out, "stddev", val_float(stat_result(&acc, .Stddev)))
		names := [?]string{"min", "q1", "median", "q3", "max"}
		for name, i in names do struct_set(out, name, val_float(quantile_of(xs, f64(i) / 4)))
		return out
	})
	vm_bind(vm, "stats.histogram", proc(vm: ^VM, a: []Value) -> Value {
		xs := present(a[0])
		bins, lo, hi := a[1].i, a[2].f, a[3].f
		if bins < 1 || bins > 1 << 24 {
			vm_raise(vm, "stats.histogram: %d is not a sensible number of bins", bins)
			return {}
		}
		if lo == hi {
			if len(xs) > 0 do lo, hi = slice.min(xs), slice.max(xs)
			if lo == hi do lo, hi = lo - 0.5, hi + 0.5
		}
		if !(hi > lo) || math.is_inf(hi - lo) {
			vm_raise(vm, "stats.histogram: from %v to %v is not a range", lo, hi)
			return {}
		}
		counts := make([]i64, bins, context.temp_allocator)
		edges := make([]f64, bins + 1, context.temp_allocator)
		for &e, i in edges do e = lo + (hi - lo) * f64(i) / f64(bins)
		edges[bins] = hi
		for x in xs {
			if x < lo || x > hi do continue
			i := clamp(int((x - lo) / (hi - lo) * f64(bins)), 0, int(bins) - 1)
			// the division may land it next to where the edges say
			if x < edges[i] do i -= 1
			else if i + 1 < int(bins) && x >= edges[i + 1] do i += 1
			counts[i] += 1
		}
		out := vm_new_struct(vm, "stats.Histogram")
		struct_set(out, "edges", give(vm, edges))
		struct_set(out, "counts", give_ints(vm, counts))
		return out
	})

	vm_bind(vm, "stats.corr", proc(vm: ^VM, a: []Value) -> Value {
		xs, ys := pairs(vm, a, "corr") or_else {}
		acc := corr_of(xs, ys)
		return val_float(stat_result(&acc, .Corr))
	})
	vm_bind(vm, "stats.covariance", proc(vm: ^VM, a: []Value) -> Value {
		xs, ys := pairs(vm, a, "covariance") or_else {}
		acc := corr_of(xs, ys)
		return val_float(acc.m_xy / f64(acc.n - 1) if acc.n > 1 else 0)
	})
	vm_bind(vm, "stats.fit", proc(vm: ^VM, a: []Value) -> Value {
		xs, ys := pairs(vm, a, "fit") or_else {}
		acc := corr_of(xs, ys)
		r := stat_result(&acc, .Corr)
		slope := acc.m_xy / acc.m2 if acc.m2 > 0 else 0
		out := vm_new_struct(vm, "stats.Line")
		struct_set(out, "slope", val_float(slope))
		struct_set(out, "intercept", val_float(acc.mean_y - slope * acc.mean))
		struct_set(out, "r2", val_float(r * r))
		return out
	})
	vm_bind(vm, "stats.dot", proc(vm: ^VM, a: []Value) -> Value {
		xs, ys := pairs(vm, a, "dot") or_else {}
		t: f64
		for x, i in xs do if x == x && ys[i] == ys[i] do t += x * ys[i]
		return val_float(t)
	})

	vm_bind(vm, "stats.cumsum", proc(vm: ^VM, a: []Value) -> Value {
		xs := floats(a[0])
		t: f64
		for &x in xs {
			if x == x do t += x
			x = t
		}
		return give(vm, xs)
	})
	vm_bind(vm, "stats.diff", proc(vm: ^VM, a: []Value) -> Value {
		xs := floats(a[0])
		if len(xs) < 2 do return give(vm, nil)
		for i in 0 ..< len(xs) - 1 do xs[i] = xs[i + 1] - xs[i]
		return give(vm, xs[:len(xs) - 1])
	})
	vm_bind(vm, "stats.rolling_mean", proc(vm: ^VM, a: []Value) -> Value {
		xs := floats(a[0])
		w := int(a[1].i)
		if w < 1 {
			vm_raise(vm, "stats.rolling_mean: a window of %d values", w)
			return {}
		}
		out := make([]f64, len(xs), context.temp_allocator)
		t: f64
		n := 0
		for x, i in xs {
			if x == x do t, n = t + x, n + 1
			if i >= w {
				if old := xs[i - w]; old == old do t, n = t - old, n - 1
			}
			if i % 4096 == 4095 { // so that rounding doesn't add up
				t, n = 0, 0
				for y in xs[max(0, i - w + 1):i + 1] do if y == y do t, n = t + y, n + 1
			}
			out[i] = t / f64(n) if n > 0 else 0
		}
		return give(vm, out)
	})
	vm_bind(vm, "stats.smooth", proc(vm: ^VM, a: []Value) -> Value {
		xs := floats(a[0])
		alpha := clamp(a[1].f, 0, 1)
		last: f64
		seen := false
		for &x in xs {
			if x == x do last = last + (x - last) * alpha if seen else x
			seen ||= x == x
			x = last
		}
		return give(vm, xs)
	})
	vm_bind(vm, "stats.zscores", proc(vm: ^VM, a: []Value) -> Value {
		acc := acc_of(present(a[0]))
		sd := stat_result(&acc, .Stddev)
		xs := floats(a[0])
		for &x in xs do x = (x - acc.mean) / sd if sd > 0 else 0
		return give(vm, xs)
	})
	vm_bind(vm, "stats.scale", proc(vm: ^VM, a: []Value) -> Value {
		xs := floats(a[0])
		for &x in xs do x = x * a[1].f + a[2].f
		return give(vm, xs)
	})
	vm_bind(vm, "stats.add", proc(vm: ^VM, a: []Value) -> Value {
		xs, ys := pairs(vm, a, "add") or_else {}
		for &x, i in xs do x += ys[i]
		return give(vm, xs)
	})
	vm_bind(vm, "stats.sub", proc(vm: ^VM, a: []Value) -> Value {
		xs, ys := pairs(vm, a, "sub") or_else {}
		for &x, i in xs do x -= ys[i]
		return give(vm, xs)
	})
	vm_bind(vm, "stats.mul", proc(vm: ^VM, a: []Value) -> Value {
		xs, ys := pairs(vm, a, "mul") or_else {}
		for &x, i in xs do x *= ys[i]
		return give(vm, xs)
	})
	vm_bind(vm, "stats.div", proc(vm: ^VM, a: []Value) -> Value {
		xs, ys := pairs(vm, a, "div") or_else {}
		for &x, i in xs do x /= ys[i]
		return give(vm, xs)
	})
	vm_bind(vm, "stats.linspace", proc(vm: ^VM, a: []Value) -> Value {
		n := a[2].i
		if n < 0 || n > 1 << 28 {
			vm_raise(vm, "stats.linspace: %d values", n)
			return {}
		}
		xs := make([]f64, n, context.temp_allocator)
		for &x, i in xs do x = a[0].f + (a[1].f - a[0].f) * f64(i) / f64(max(n - 1, 1))
		if n > 1 do xs[n - 1] = a[1].f
		return give(vm, xs)
	})

	vm_bind(vm, "stats._moments", proc(vm: ^VM, a: []Value) -> Value {
		xs := present(a[0])
		acc := acc_of(xs)
		lo, hi: f64
		if len(xs) > 0 do lo, hi = slice.min(xs), slice.max(xs)
		return give(vm, {f64(acc.n), lo, hi, acc.mean, acc.m2})
	})
	vm_bind(vm, "stats._bins", proc(vm: ^VM, a: []Value) -> Value {
		counts := make(map[i64]i64, 64, context.temp_allocator)
		for x in present(a[0]) do counts[bin_of(x)] += 1
		keys, _ := slice.map_keys(counts, context.temp_allocator)
		slice.sort(keys)
		flat := make([]i64, len(keys) * 2, context.temp_allocator)
		for k, i in keys do flat[i * 2], flat[i * 2 + 1] = k, counts[k]
		return give_ints(vm, flat)
	})
	vm_bind(vm, "stats._quantile", proc(vm: ^VM, a: []Value) -> Value {
		Bin :: struct { v: f64, n: i64 }
		bins := make([]Bin, slice_len(a[0]) / 2, context.temp_allocator)
		total: i64
		for &b, i in bins {
			b = {bin_value(as_int(slice_get(a[0], i * 2))), as_int(slice_get(a[0], i * 2 + 1))}
			total += b.n
		}
		slice.sort_by(bins, proc(x, y: Bin) -> bool { return x.v < y.v })
		at := i64(math.round(clamp(a[1].f, 0, 1) * f64(total - 1)))
		for b in bins {
			at -= b.n
			if at < 0 do return val_float(b.v)
		}
		return val_float(0)
	})
}
