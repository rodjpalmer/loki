# API — `loki:stats`

Statistics of `float[]`, in the manner of numpy, and summaries that can be merged, in the manner of ClickHouse's `-State` and `-Merge`. A core module: every VM has it. Source of truth: `STATS_MODULE` in [`loki/stats_mod.odin`](../../../loki/stats_mod.odin).

```c
import "loki:stats";
```

For statistics per group, let the query do it: `stddev`, `median`, `quantile`, `corr` and others are [aggregates](data.md#aggregates). How the two fit together is in [HOWTO — data and queries](../../HOWTO/data-and-queries.md).

- `variance` and `stddev` are those of a sample (they divide by n − 1).
- `NaN` stands for a missing value and is left out. Functions that return an array keep its place: `cumsum` and `smooth` carry the last value on, `rolling_mean` takes the mean of the others.
- Of no values at all, each statistic is 0.
- Arrays that have to be as long as each other and aren't are a mistake in the script: a runtime error.

## One array

| Signature | Notes |
|---|---|
| `float sum(xs)`, `mean(xs)`, `variance(xs)`, `stddev(xs)`, `min(xs)`, `max(xs)`, `median(xs)` | |
| `float quantile(float[] xs, float q)` | `q` from 0 to 1. Between two values it takes the point on the line between them |
| `float[] quantiles(float[] xs, float[] qs)` | Several, sorting only once |
| `Described describe(float[] xs)` | `count`, `mean`, `stddev`, `min`, `q1`, `median`, `q3`, `max` |
| `Histogram histogram(float[] xs, int bins, float from_ = 0, float to = 0)` | `edges` (one more than bins) and `counts`. Without a range: from the smallest to the largest. Values outside are not counted |

## Two arrays

| Signature | Notes |
|---|---|
| `float corr(xs, ys)`, `covariance(xs, ys)`, `dot(xs, ys)` | A pair with a `NaN` is left out |
| `Line fit(xs, ys)` | Least squares: `slope`, `intercept`, `r2`, and `at(x)` |

## New arrays

| Signature | Notes |
|---|---|
| `float[] cumsum(xs)`, `diff(xs)` | Running total; difference to the value before (one shorter) |
| `float[] rolling_mean(xs, int window)` | Mean of the last `window` values, of fewer at the start |
| `float[] smooth(xs, float alpha)` | Exponential moving average |
| `float[] zscores(xs)` | How many standard deviations from the mean |
| `float[] scale(xs, float by, float plus = 0)` | `x * by + plus` |
| `float[] add(xs, ys)`, `sub`, `mul`, `div` | Value by value |
| `float[] linspace(float from_, float to, int count)` | Evenly spaced, both ends included |

## `stats.Summary`

What is worth knowing about values that aren't kept: a few numbers, and a count per size of value. Any number of summaries can be merged, in any order, so make one per hour, file or worker. It can be sent to and from a spawned function.

```c
stats.Summary week = stats.Summary{};
for (float[] day : days) week.merge(stats.summarize(day));
print(week.count, week.mean, week.stddev(), week.quantile(0.99));
```

| Member | Notes |
|---|---|
| `Summary summarize(float[] xs)` | A new one (in the module, not a method) |
| `void add(float x)`, `void add_all(float[] xs)` | `add_all` is much faster than many `add` |
| `void merge(Summary other)` | As good as having added what `other` has seen |
| `int count`, `float min`, `max`, `mean` | |
| `float sum()`, `variance()`, `stddev()` | |
| `float quantile(float q)`, `float median()` | Within 1% of a value that was there |
