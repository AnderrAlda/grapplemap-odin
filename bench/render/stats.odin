package bench_render

import "core:fmt"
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

// verdict compares the modern path's p95 with `target_ms` for a target of w×h with `samples` MSAA samples against the
// wanted size tw×th and sample count `ts`. Another sample count measured something else: not comparable. The cost is
// mostly fill rate, so a target smaller than wanted can only give a lower bound: a miss there is still a miss at the
// wanted size, a hit proves nothing. The text is on the temp allocator.
verdict :: proc(p95, target_ms: f64, w, h, samples, tw, th, ts: int) -> string {
	switch {
	case samples != ts:
		return fmt.tprintf("not comparable (%d MSAA samples, not %d)", samples, ts)
	case w == tw && h == th:
		return "target met" if p95 <= target_ms else "target MISSED (escalate with these numbers)"
	case w <= tw && h <= th:
		if p95 > target_ms {
			return fmt.tprintf("miss (lower bound: target smaller than %dx%d)", tw, th)
		}
		return fmt.tprintf(
			"not comparable (target smaller than %dx%d: a hit here proves nothing)",
			tw,
			th,
		)
	}
	return fmt.tprintf("not comparable (target size differs from %dx%d)", tw, th)
}

// all_zero is true when every sample is 0 (or there are none): a driver that accepts timer queries but never
// counts gives that, and the per-pass rows would be noise.
all_zero :: proc(samples: []f64) -> bool {
	for s in samples {
		if s != 0 {
			return false
		}
	}
	return true
}

NS_PER_MS :: 1_000_000
PERCENT :: 100

// ns_to_ms converts a GL timer query result (nanoseconds) to milliseconds.
ns_to_ms :: proc(ns: u64) -> f64 {
	return f64(ns) / NS_PER_MS
}

// share_percent is `part` as a percentage of `whole`; 0 when `whole` is not positive (no frame time to share).
share_percent :: proc(part, whole: f64) -> f64 {
	if whole <= 0 {
		return 0
	}
	return part / whole * PERCENT
}
