package bench_render

import "core:slice"

// percentile is the nearest-rank percentile of `sorted` (ascending, non-empty): the sample at rank ceil(p/100 * n),
// so the result is always a measured value. `p` is clamped to [0, 100]; an empty slice gives 0.
percentile :: proc(sorted: []f64, p: f64) -> f64 {
	n := len(sorted)
	if n == 0 {
		return 0
	}
	clamped := clamp(p, 0, 100)
	rank := int(clamped / 100 * f64(n))
	if f64(rank) < clamped / 100 * f64(n) {
		rank += 1 // ceil
	}
	return sorted[clamp(rank - 1, 0, n - 1)]
}

// Summary is the report of one path's samples (milliseconds per frame).
Summary :: struct {
	p50, p95, max: f64,
}

// summarize sorts a copy of `samples` (the caller's order is kept) and reads p50, p95 and the maximum.
summarize :: proc(samples: []f64, allocator := context.allocator) -> Summary {
	if len(samples) == 0 {
		return {}
	}
	sorted := slice.clone(samples, allocator)
	defer delete(sorted, allocator)
	slice.sort(sorted)
	return {
		p50 = percentile(sorted, 50),
		p95 = percentile(sorted, 95),
		max = sorted[len(sorted) - 1],
	}
}
