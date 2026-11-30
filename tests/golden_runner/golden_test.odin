package golden_runner

import "app:core"
import "app:render"
import "core:fmt"
import "core:os"
import "core:testing"
import rl "vendor:raylib"

// The golden test: renders every case of GOLDEN_SET in a hidden window and compares the decoded pixels, exactly,
// with `tests/golden/<name>.png`. Run it with `./build.sh test-golden`, in the pinned Mesa image (tools/golden): the
// images are only the same there. There is one test proc with GL because the context lives on one thread.
//
// `-define:GOLDEN_UPDATE=true` (`./build.sh test-golden --update`) writes the PNGs instead of comparing. A
// difference writes `tests/golden/_actual/<name>.png` and `<name>-diff.png` and the test goes on, so every case
// is reported.

GOLDEN_UPDATE :: #config(GOLDEN_UPDATE, false)

@(test)
golden_images :: proc(t: ^testing.T) {
	data, rerr := os.read_entire_file(DB_PATH, context.allocator)
	if rerr != nil {
		testing.expectf(
			t,
			false,
			"cannot read %s (git submodule update --init): %v",
			DB_PATH,
			rerr,
		)
		return
	}
	g, lerr := core.load_graph(data)
	delete(data)
	free_all(context.temp_allocator)
	if lerr != nil {
		testing.expectf(t, false, "cannot load %s: %v", DB_PATH, lerr)
		return
	}
	defer core.graph_destroy(&g)

	rl.SetTraceLogLevel(.WARNING)
	rl.SetConfigFlags({.WINDOW_HIDDEN})
	rl.InitWindow(IMAGE_WIDTH, IMAGE_HEIGHT, "golden")
	if !rl.IsWindowReady() {
		// No CloseWindow: raylib never set up rlgl, and closing would dereference its null GL procs.
		testing.expect(t, false, "no GL context (run it with ./build.sh test-golden: xvfb + Mesa)")
		return
	}
	defer rl.CloseWindow()
	scene: render.Reference_Renderer
	if err := render.reference_init(&scene); err != .None {
		testing.expectf(t, false, "reference renderer: %v", err)
		return
	}
	defer render.reference_destroy(&scene)

	for c in GOLDEN_SET {
		check_case(t, &g, &scene, c)
		free_all(context.temp_allocator)
	}
}

@(private = "file")
check_case :: proc(
	t: ^testing.T,
	g: ^core.Graph,
	scene: ^render.Reference_Renderer,
	c: Golden_Case,
) {
	pos, perr := case_position(g, c)
	if perr != .None {
		testing.expectf(t, false, "%s: cannot build the position: %v", c.name, perr)
		return
	}
	size := 3 * IMAGE_WIDTH * IMAGE_HEIGHT
	ours := make([]u8, size)
	defer delete(ours)
	if err := render.render_image(
		scene,
		pos,
		IMAGE_HEADING,
		IMAGE_WIDTH,
		IMAGE_HEIGHT,
		render.IMAGE_OPTIONS_DEFAULT,
		ours,
	); err != .None {
		testing.expectf(t, false, "%s: render_image: %v", c.name, err)
		return
	}
	path := fmt.ctprintf("%s/%s.png", GOLDEN_DIR, c.name)
	when GOLDEN_UPDATE {
		if !write_png(path, ours) {
			testing.expectf(t, false, "%s: cannot write %s", c.name, path)
		} else {
			fmt.printfln("golden: wrote %s", path)
		}
		return
	}

	golden, ok := load_png(path)
	if !ok {
		testing.expectf(
			t,
			false,
			"%s: missing or unreadable golden %s (./build.sh test-golden --update)",
			c.name,
			path,
		)
		write_actual(c.name, ours, nil)
		return
	}
	defer delete(golden)
	mask := make([]bool, IMAGE_WIDTH * IMAGE_HEIGHT)
	defer delete(mask)
	d, err := compare_rgb(ours, golden, IMAGE_WIDTH, IMAGE_HEIGHT, mask)
	if err != .None {
		testing.expectf(
			t,
			false,
			"%s: %s is not %dx%d RGB8",
			c.name,
			path,
			IMAGE_WIDTH,
			IMAGE_HEIGHT,
		)
		return
	}
	if d.differing > 0 {
		testing.expectf(
			t,
			false,
			"%s: %d pixels differ from %s (max channel delta %d); see %s/",
			c.name,
			d.differing,
			path,
			d.max_delta,
			ACTUAL_DIR,
		)
		write_actual(c.name, ours, mask)
	}
}

// write_actual leaves `_actual/<name>.png` and, with a `mask`, `_actual/<name>-diff.png` for the CI artifact.
@(private = "file")
write_actual :: proc(name: string, ours: []u8, mask: []bool) {
	if err := os.make_directory_all(ACTUAL_DIR); err != nil && !os.is_directory(ACTUAL_DIR) {
		fmt.eprintfln("golden: cannot create %s: %v", ACTUAL_DIR, err)
		return
	}
	write_png(fmt.ctprintf("%s/%s.png", ACTUAL_DIR, name), ours)
	if mask != nil {
		diff := make([]u8, len(ours))
		defer delete(diff)
		diff_image(ours, mask, diff)
		write_png(fmt.ctprintf("%s/%s-diff.png", ACTUAL_DIR, name), diff)
	}
}

@(private = "file")
write_png :: proc(path: cstring, rgb: []u8) -> bool {
	img := rl.Image {
		data    = raw_data(rgb),
		width   = IMAGE_WIDTH,
		height  = IMAGE_HEIGHT,
		mipmaps = 1,
		format  = .UNCOMPRESSED_R8G8B8,
	}
	return bool(rl.ExportImage(img, path))
}

// load_png decodes `path` as RGB8 (a copy in our allocator). Any size other than the set's is returned as is, so that
// `compare_rgb` reports it as a mismatch.
@(private = "file")
load_png :: proc(path: cstring) -> (rgb: []u8, ok: bool) {
	img := rl.LoadImage(path)
	if !rl.IsImageValid(img) {
		return nil, false
	}
	defer rl.UnloadImage(img)
	rl.ImageFormat(&img, .UNCOMPRESSED_R8G8B8)
	n := 3 * int(img.width) * int(img.height)
	rgb = make([]u8, n)
	copy(rgb, ([^]u8)(img.data)[:n])
	if int(img.width) != IMAGE_WIDTH || int(img.height) != IMAGE_HEIGHT {
		delete(rgb)
		return make([]u8, 0), true // wrong size: compare_rgb fails it
	}
	return rgb, true
}
