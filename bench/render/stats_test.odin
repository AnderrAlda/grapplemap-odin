package bench_render

import "core:testing"

@(test)
test_percentile_odd_count :: proc(t: ^testing.T) {
	s := []f64{1, 2, 3, 4, 5}
	testing.expect_value(t, percentile(s, 50), 3)
	testing.expect_value(t, percentile(s, 100), 5)
	testing.expect_value(t, percentile(s, 0), 1)
}

@(test)
test_percentile_even_count :: proc(t: ^testing.T) {
	s := []f64{1, 2, 3, 4}
	testing.expect_value(t, percentile(s, 50), 2) // nearest rank: ceil(0.5 * 4) = 2
	testing.expect_value(t, percentile(s, 75), 3)
}

@(test)
test_percentile_p95_of_hundred :: proc(t: ^testing.T) {
	s: [100]f64
	for i in 0 ..< len(s) {
		s[i] = f64(i + 1)
	}
	testing.expect_value(t, percentile(s[:], 95), 95)
	testing.expect_value(t, percentile(s[:], 50), 50)
}

@(test)
test_percentile_single_and_empty :: proc(t: ^testing.T) {
	testing.expect_value(t, percentile([]f64{7}, 95), 7)
	testing.expect_value(t, percentile([]f64{7}, 50), 7)
	testing.expect_value(t, percentile({}, 50), 0)
}

@(test)
test_summarize_unsorted_keeps_input :: proc(t: ^testing.T) {
	s := []f64{5, 1, 4, 2, 3}
	sum := summarize(s)
	testing.expect_value(t, sum.p50, 3)
	testing.expect_value(t, sum.p95, 5)
	testing.expect_value(t, sum.max, 5)
	testing.expect_value(t, s[0], 5)
}

@(test)
test_verdict :: proc(t: ^testing.T) {
	testing.expect_value(t, verdict(10, 16.6, 1920, 1080, 4, 1920, 1080, 4), "target met")
	testing.expect_value(
		t,
		verdict(20, 16.6, 1920, 1080, 4, 1920, 1080, 4),
		"target MISSED (escalate with these numbers)",
	)
	testing.expect_value(
		t,
		verdict(27, 16.6, 1470, 918, 4, 1920, 1080, 4),
		"miss (lower bound: target smaller than 1920x1080)",
	)
	testing.expect_value(
		t,
		verdict(10, 16.6, 1470, 918, 4, 1920, 1080, 4),
		"not comparable (target smaller than 1920x1080: a hit here proves nothing)",
	)
	testing.expect_value(
		t,
		verdict(30, 16.6, 2560, 1440, 4, 1920, 1080, 4),
		"not comparable (target size differs from 1920x1080)",
	)
}

@(test)
test_verdict_samples_differ :: proc(t: ^testing.T) {
	// A driver that gave another sample count measured something else: no hit or miss either way.
	testing.expect_value(
		t,
		verdict(10, 16.6, 1920, 1080, 2, 1920, 1080, 4),
		"not comparable (2 MSAA samples, not 4)",
	)
	testing.expect_value(
		t,
		verdict(30, 16.6, 1920, 1080, 8, 1920, 1080, 4),
		"not comparable (8 MSAA samples, not 4)",
	)
}

@(test)
test_all_zero :: proc(t: ^testing.T) {
	testing.expect(t, all_zero({0, 0, 0}))
	testing.expect(t, all_zero({}))
	testing.expect(t, !all_zero({0, 0.01, 0}))
}

@(test)
test_ns_to_ms :: proc(t: ^testing.T) {
	testing.expect_value(t, ns_to_ms(0), 0)
	testing.expect_value(t, ns_to_ms(1_500_000), 1.5)
	testing.expect_value(t, ns_to_ms(16_600_000), 16.6)
}

@(test)
test_share_percent :: proc(t: ^testing.T) {
	testing.expect_value(t, share_percent(5, 20), 25)
	testing.expect_value(t, share_percent(20, 20), 100)
	testing.expect_value(t, share_percent(3, 0), 0) // no frame time: no share, not +Inf
	testing.expect_value(t, share_percent(3, -1), 0)
}
