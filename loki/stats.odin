package loki

import "core:math"
import "core:slice"

// ---------------------------------------------------------------------------
// Statistics: also copied into the programs that loki-tp writes
// ---------------------------------------------------------------------------

Query_Agg_Op :: enum u8 {
	Count,
	Sum,
	Avg,
	Min,
	Max,
	Count_Distinct,
	Stddev,   // these: see stats.odin
	Variance,
	Median,
	Quantile, // with a parameter
	Corr,     // of two columns
}

// Collects numbers in a Stat_Acc.
agg_is_stat :: proc(op: Query_Agg_Op) -> bool {
	return op >= .Stddev
}

// Running statistics, shared by the query backends (stddev, variance, median,
// quantile and corr after `aggregate`) and by loki:stats. All zeros is empty.
Stat_Acc :: struct {
	n:                  i64,
	mean, m2:           f64, // of x (Welford: exact enough without a second pass)
	mean_y, m2_y, m_xy: f64, // of y, for corr
	q:                  f64, // the quantile asked for
	values:             [dynamic]f64, // median and quantile need them all
}

// y: the second value of corr, or the quantile (0 to 1) of quantile.
stat_add :: proc(acc: ^Stat_Acc, op: Query_Agg_Op, x: f64, y: f64 = 0) {
	acc.n += 1
	#partial switch op {
	case .Median, .Quantile:
		acc.q = y if op == .Quantile else 0.5
		append(&acc.values, x)
	case .Corr:
		n := f64(acc.n)
		dx, dy := x - acc.mean, y - acc.mean_y
		acc.mean += dx / n
		acc.mean_y += dy / n
		acc.m2 += dx * (x - acc.mean)
		acc.m2_y += dy * (y - acc.mean_y)
		acc.m_xy += dx * (y - acc.mean_y)
	case:
		dx := x - acc.mean
		acc.mean += dx / f64(acc.n)
		acc.m2 += dx * (x - acc.mean)
	}
}

// 0 where there are too few values to tell. Sorts the values of a quantile.
stat_result :: proc(acc: ^Stat_Acc, op: Query_Agg_Op) -> f64 {
	#partial switch op {
	case .Variance: return acc.m2 / f64(acc.n - 1) if acc.n > 1 else 0
	case .Stddev:   return math.sqrt(acc.m2 / f64(acc.n - 1)) if acc.n > 1 else 0
	case .Median, .Quantile:
		slice.sort(acc.values[:])
		return quantile_of(acc.values[:], acc.q)
	case .Corr:
		d := math.sqrt(acc.m2) * math.sqrt(acc.m2_y)
		return clamp(acc.m_xy / d, -1, 1) if d > 0 else 0
	}
	return 0
}

stat_free :: proc(acc: ^Stat_Acc) {
	delete(acc.values)
	acc^ = {}
}

// Between two values it takes the point on the line between them, as numpy and
// Postgres' percentile_cont do.
quantile_of :: proc(sorted: []f64, q: f64) -> f64 {
	if len(sorted) == 0 do return 0
	at := clamp(q, 0, 1) * f64(len(sorted) - 1)
	i := int(at)
	if i + 1 >= len(sorted) do return sorted[len(sorted) - 1]
	return sorted[i] + (sorted[i + 1] - sorted[i]) * (at - f64(i))
}
