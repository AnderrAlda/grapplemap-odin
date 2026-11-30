package golden_runner

// Exact pixel comparison of two RGB8 images and the diff image of a failure. Pure: no GL, no files. This is a small
// copy of the idea of `tools/golden/measure` (compare.odin, main.odin): that one measures against the oracle with a
// tolerance and swaps its BGR, and lives in a package with a `main`, so it is not imported.

DIFF_MARK :: [3]u8{255, 0, 255} // differing pixels in the diff image
FADE_BASE :: 192 // faded pixel = FADE_BASE + mean(r, g, b) / FADE_DIVISOR: light grey, so the marks stand out
FADE_DIVISOR :: 4
#assert(FADE_BASE + 255 / FADE_DIVISOR <= 255)

Compare_Error :: enum {
	None,
	Size_Mismatch, // a buffer is not `3·w·h` bytes
}

Diff :: struct {
	differing: int, // pixels where any channel differs
	max_delta: int, // the largest channel difference
}

// compare_rgb compares `ours` with `golden` (RGB8, `w × h`, top row first). `mask[y·w + x]` (optional, `w·h` long)
// is set to whether that pixel differs.
compare_rgb :: proc(
	ours, golden: []u8,
	w, h: int,
	mask: []bool = nil,
) -> (
	d: Diff,
	err: Compare_Error,
) {
	n := w * h
	if len(ours) != 3 * n || len(golden) != 3 * n || (mask != nil && len(mask) != n) {
		return {}, .Size_Mismatch
	}
	for i in 0 ..< n {
		delta := 0
		for ch in 0 ..< 3 {
			delta = max(delta, abs(int(ours[3 * i + ch]) - int(golden[3 * i + ch])))
		}
		if mask != nil {
			mask[i] = delta > 0
		}
		if delta > 0 {
			d.differing += 1
			d.max_delta = max(d.max_delta, delta)
		}
	}
	return d, .None
}

// diff_image writes into `out` (`3·w·h`) a faded copy of `ours` with the pixels of `mask` in DIFF_MARK.
diff_image :: proc(ours: []u8, mask: []bool, out: []u8) {
	assert(len(ours) == 3 * len(mask) && len(out) == len(ours), "diff_image: buffer sizes")
	for marked, i in mask {
		c := DIFF_MARK
		if !marked {
			v := u8(
				FADE_BASE +
				(int(ours[3 * i]) + int(ours[3 * i + 1]) + int(ours[3 * i + 2])) /
					3 /
					FADE_DIVISOR,
			)
			c = {v, v, v}
		}
		out[3 * i], out[3 * i + 1], out[3 * i + 2] = c[0], c[1], c[2]
	}
}
