package main

import "core:testing"

@(test)
test_ui_timing_stats :: proc(t: ^testing.T) {
	s: [100]f64
	for i in 0 ..< 100 {
		s[i] = f64(100 - i) // unsorted: 100 … 1
	}
	p50, p95, max := ui_timing_stats(s[:])
	testing.expect_value(t, p50, 50.0)
	testing.expect_value(t, p95, 95.0)
	testing.expect_value(t, max, 100.0)
	a, b, c := ui_timing_stats({})
	testing.expect_value(t, a + b + c, 0.0)
	one, _, _ := ui_timing_stats({7})
	testing.expect_value(t, one, 7.0)
}

@(test)
test_ui_timing_buffer_full :: proc(t: ^testing.T) {
	tm := new(Ui_Timing)
	defer free(tm)
	tm.enabled = true
	for _ in 0 ..< UI_TIMING_MAX_SAMPLES + 10 {
		tm.frame[.Logic] = 1
		ui_timing_end_frame(tm)
	}
	testing.expect_value(t, tm.count, UI_TIMING_MAX_SAMPLES)
	tm.enabled = false
	tm.count = 0
	ui_timing_end_frame(tm)
	testing.expect_value(t, tm.count, 0)
}

@(test)
test_ui_timing_report_sections :: proc(t: ^testing.T) {
	tm := new(Ui_Timing)
	defer free(tm)
	tm.enabled = true
	for i in 1 ..= 100 {
		tm.frame[.Logic] = f64(i)
		tm.frame[.Minimap_Draw] = 1
		tm.frame[.Minimap_Submit] = 0.5
		tm.frame[.Panel_Draw] = 2
		tm.frame[.Panel_Submit] = 0.25
		tm.frame[.Pre_Flush] = 10 // not part of the total
		tm.cuts = 6
		ui_timing_end_frame(tm)
	}
	testing.expect_value(t, tm.total[0], 4.75)
	want :=
		"ui cpu: frames=100 p50=53.750 p95=98.750 max=103.750 ms\n" +
		"ui cpu: Logic p50=50.000 p95=95.000 max=100.000 ms\n" +
		"ui cpu: Minimap_Draw p50=1.000 p95=1.000 max=1.000 ms\n" +
		"ui cpu: Minimap_Submit p50=0.500 p95=0.500 max=0.500 ms\n" +
		"ui cpu: Panel_Draw p50=2.000 p95=2.000 max=2.000 ms\n" +
		"ui cpu: Panel_Submit p50=0.250 p95=0.250 max=0.250 ms\n" +
		"ui cpu: Pre_Flush p50=10.000 p95=10.000 max=10.000 ms\n" +
		"ui cpu: flushes p50=6 max=6 (scissor cuts per frame)"
	testing.expect_value(t, ui_timing_report(tm), want)
	free_all(context.temp_allocator)
}

@(test)
test_parse_args_ui_timing :: proc(t: ^testing.T) {
	_, ok := parse_args({"app", "--show", "p1", "--ui-timing"})
	when ODIN_DEBUG {
		testing.expect(t, ok)
		s, _ := parse_args({"app", "--ui-timing"})
		testing.expect(t, s.ui_timing)
		_, ok = parse_args({"app", "--headless", "--load", "db.txt", "--ui-timing"})
		testing.expect(t, !ok, "--ui-timing needs the window")
		_, ok = parse_args({"app", "--image", "p96", "o.png", "--ui-timing"})
		testing.expect(t, !ok, "--ui-timing does not apply to --image")
	} else {
		testing.expect(t, !ok, "release builds reject the debug-only options")
	}
}
