package main

import "core:fmt"
import "core:slice"
import "core:strings"
import "core:time"
import "vendor:raylib/rlgl"

// `--ui-timing` (debug builds): the CPU time the viewer spends per frame in the UI code (panel update, mini-map
// relayout/update/draw, panel draw). `*_Draw` sections count the raylib command emission; the `*_Submit` sections
// force the pending render batch out (`rlgl.DrawRenderBatchActive`) right after, so the driver/GPU side of the UI is
// timed apart from the emission. The rest of the batch goes out in `EndDrawing`, which is not measured.
UI_TIMING_MAX_SAMPLES :: 1 << 16
UI_TIMING_P50 :: 0.50
UI_TIMING_P95 :: 0.95

// The sections of the UI code that are timed; the frame total is their sum except `Pre_Flush`.
Ui_Section :: enum {
	Logic, // panel update, mini-map relayout and update
	Minimap_Draw,
	Minimap_Submit, // batch flush right after the mini-map draw
	Panel_Draw,
	Panel_Submit, // batch flush right after the panel draw
	Pre_Flush, // batch flush before the UI draws (the scene's and the HUD's pending work); not part of the total
}

Ui_Timing :: struct {
	enabled:     bool,
	frame:       [Ui_Section]f64, // ms accumulated in the current frame, per section
	count:       int,
	samples:     [Ui_Section][UI_TIMING_MAX_SAMPLES]f64, // ms per frame; frames past the capacity are not recorded
	total:       [UI_TIMING_MAX_SAMPLES]f64, // ms per frame, all sections but `Pre_Flush`
	cuts:        int, // scissor begin/end calls (each one cuts the batch) in the current frame's UI draw
	cut_samples: [UI_TIMING_MAX_SAMPLES]f64, // scissor cuts per frame
}

// ui_timing_start returns the tick to hand to `ui_timing_stop`; a zero tick when disabled (no clock read).
ui_timing_start :: proc(t: ^Ui_Timing) -> time.Tick {
	return time.tick_now() if t != nil && t.enabled else {}
}

// ui_timing_stop adds the time since `since` to `section` in the current frame.
ui_timing_stop :: proc(t: ^Ui_Timing, since: time.Tick, section: Ui_Section) {
	if t != nil && t.enabled {
		t.frame[section] += time.duration_milliseconds(time.tick_diff(since, time.tick_now()))
	}
}

// ui_timing_flush forces the pending render batch out and adds the time it took to `section`. It changes the order
// in which the batch is sent, so it only runs with `--ui-timing`.
ui_timing_flush :: proc(t: ^Ui_Timing, section: Ui_Section) {
	if t != nil && t.enabled {
		tick := time.tick_now()
		rlgl.DrawRenderBatchActive()
		ui_timing_stop(t, tick, section)
	}
}

// ui_timing_end_frame stores the frame's sums and resets them.
ui_timing_end_frame :: proc(t: ^Ui_Timing) {
	if t == nil || !t.enabled {
		return
	}
	if t.count < UI_TIMING_MAX_SAMPLES {
		sum: f64
		for section in Ui_Section {
			t.samples[section][t.count] = t.frame[section]
			if section != .Pre_Flush {
				sum += t.frame[section]
			}
		}
		t.total[t.count] = sum
		t.cut_samples[t.count] = f64(t.cuts)
		t.count += 1
	}
	t.frame = {}
	t.cuts = 0
}

// ui_timing_stats returns the p50, p95 (nearest rank) and max of `samples` (all 0 when empty). Sorts a copy.
ui_timing_stats :: proc(
	samples: []f64,
	allocator := context.temp_allocator,
) -> (
	p50, p95, max: f64,
) {
	if len(samples) == 0 {
		return
	}
	sorted := slice.clone(samples, allocator)
	slice.sort(sorted)
	rank :: proc(sorted: []f64, q: f64) -> f64 {
		i := int(q * f64(len(sorted)))
		if f64(i) < q * f64(len(sorted)) {
			i += 1
		}
		return sorted[clamp(i - 1, 0, len(sorted) - 1)]
	}
	return rank(sorted, UI_TIMING_P50), rank(sorted, UI_TIMING_P95), sorted[len(sorted) - 1]
}

// ui_timing_report formats the lines printed to stderr on exit: the total (without `Pre_Flush`), one line per
// section, then the scissor cuts per frame (only those: texture switches are not counted).
ui_timing_report :: proc(t: ^Ui_Timing, allocator := context.temp_allocator) -> string {
	b := strings.builder_make(allocator)
	p50, p95, max := ui_timing_stats(t.total[:t.count], allocator)
	fmt.sbprintf(&b, "ui cpu: frames=%d p50=%.3f p95=%.3f max=%.3f ms", t.count, p50, p95, max)
	for section in Ui_Section {
		p50, p95, max = ui_timing_stats(t.samples[section][:t.count], allocator)
		fmt.sbprintf(&b, "\nui cpu: %v p50=%.3f p95=%.3f max=%.3f ms", section, p50, p95, max)
	}
	p50, _, max = ui_timing_stats(t.cut_samples[:t.count], allocator)
	fmt.sbprintf(&b, "\nui cpu: flushes p50=%.0f max=%.0f (scissor cuts per frame)", p50, max)
	return strings.to_string(b)
}
