package render

import "app:core"
import "core:math"
import "core:testing"

// SHADOW_TEST_EPS bounds the f64 rounding of a corner mapped to the NDC cube's faces.
@(private = "file")
SHADOW_TEST_EPS :: 1e-9

// SHADOW_TEST_FAR_EPS bounds the f64 rounding of NDC for a pose 15 m from the origin (larger coordinates, so larger
// absolute rounding than SHADOW_TEST_EPS).
@(private = "file")
SHADOW_TEST_FAR_EPS :: 1e-6

@(private = "file")
corners :: proc(box: Aabb) -> (out: [8]core.V3) {
	for &c, i in out {
		for axis in 0 ..< 3 {
			c[axis] = i & (1 << uint(axis)) != 0 ? box.max[axis] : box.min[axis]
		}
	}
	return
}

@(private = "file")
TEST_BOXES := [core.PLAYER_COUNT]Aabb {
	{min = {-0.4, -0.05, -0.3}, max = {0.3, 1.8, 0.35}},
	{min = {0.1, -0.05, -0.6}, max = {0.9, 1.1, 0.2}},
}

@(private = "file")
shift :: proc(box: Aabb, d: core.V3) -> Aabb {
	return {min = box.min + d, max = box.max + d}
}

@(test)
test_shadow_frustum_contains_boxes :: proc(t: ^testing.T) {
	// Every corner of both boxes lands inside the NDC cube, for the rig's key at several yaws and a vertical light.
	dirs := [?]core.V3 {
		light_rig(Camera{orientation = {0, 0, 2.9}}).key,
		light_rig(Camera{orientation = {1.3, 0.4, 2.9}}).key,
		light_rig(Camera{orientation = {-2.2, -0.3, 2.9}}).key,
		{0, 1, 0},
		{0, -1, 0},
		normalize({0.001, 1, 0}),
	}
	for dir in dirs {
		f := shadow_frustum(TEST_BOXES[:], dir)
		for box in TEST_BOXES {
			for c in corners(box) {
				ndc := shadow_ndc(f.view_proj, c)
				for axis in 0 ..< 3 {
					testing.expectf(
						t,
						abs(ndc[axis]) <= 1 + SHADOW_TEST_EPS,
						"dir %v: corner %v → ndc %v",
						dir,
						c,
						ndc,
					)
				}
			}
		}
	}
}

@(test)
test_shadow_frustum_depth_toward_light :: proc(t: ^testing.T) {
	// A point closer to the light has a smaller depth (it occludes the farther one).
	dir := light_rig(Camera{orientation = {0.7, 0.2, 2.9}}).key
	f := shadow_frustum(TEST_BOXES[:], dir)
	p := core.V3{0.1, 0.5, 0}
	near := shadow_ndc(f.view_proj, p + dir * 0.2)
	far := shadow_ndc(f.view_proj, p - dir * 0.2)
	testing.expect(t, near.z < far.z)
	// Same xy: moving along the light only changes the depth.
	testing.expect(
		t,
		abs(near.x - far.x) < SHADOW_TEST_EPS && abs(near.y - far.y) < SHADOW_TEST_EPS,
	)
}

@(test)
test_shadow_frustum_min_extent :: proc(t: ^testing.T) {
	// A tiny box still gets a frustum of at least SHADOW_MIN_EXTENT on every axis (texel never below that / size).
	tiny := [?]Aabb{{min = {0, 0, 0}, max = {0.01, 0.01, 0.01}}}
	f := shadow_frustum(tiny[:], light_rig(Camera{orientation = {0.3, 0, 2.9}}).key)
	for e in f.extent {
		testing.expect(t, e >= SHADOW_MIN_EXTENT)
	}
	testing.expect_value(t, f.texel, f.extent.x / SHADOW_MAP_SIZE)
	// The tiny box sits in the middle: its centre maps to (0, 0) in x and y.
	c := shadow_ndc(f.view_proj, {0.005, 0.005, 0.005})
	testing.expect(t, abs(c.x) < SHADOW_TEST_EPS && abs(c.y) < SHADOW_TEST_EPS)
}

@(test)
test_shadow_frustum_far_from_origin :: proc(t: ^testing.T) {
	// The frustum follows the players, not the origin: the same pose 12 m away has the same texel size and maps
	// its corners to the same NDC.
	dir := light_rig(Camera{orientation = {0.5, 0.3, 2.9}}).key
	d := core.V3{12, 0, -9}
	far := [?]Aabb{shift(TEST_BOXES[0], d), shift(TEST_BOXES[1], d)}
	a := shadow_frustum(TEST_BOXES[:], dir)
	b := shadow_frustum(far[:], dir)
	testing.expect(t, abs(a.texel - b.texel) < SHADOW_TEST_EPS)
	for c in corners(TEST_BOXES[1]) {
		na := shadow_ndc(a.view_proj, c)
		nb := shadow_ndc(b.view_proj, c + d)
		for axis in 0 ..< 3 {
			testing.expect(t, abs(na[axis] - nb[axis]) < SHADOW_TEST_FAR_EPS)
		}
	}
}

@(test)
test_shadow_frustum_turns_with_yaw :: proc(t: ^testing.T) {
	// The key turns with the camera's yaw: for a box symmetric under a quarter turn, the frustum of the turned key
	// sees the turned point where the first frustum saw the point.
	box := [?]Aabb{{min = {-0.5, 0, -0.5}, max = {0.5, 1.6, 0.5}}}
	yaw :: math.PI / 2 // exact: core.PI is the original's 3.141593, whose quarter turn would not map the box onto itself
	a := shadow_frustum(box[:], light_rig(Camera{orientation = {0, 0.2, 2.9}}).key)
	b := shadow_frustum(box[:], light_rig(Camera{orientation = {yaw, 0.2, 2.9}}).key)
	turn := yrot(-yaw) // the rig's key: rotate_dir(yrot(−yaw), key_dir_yaw0())
	for p in ([]core.V3{{0.2, 0.7, -0.3}, {-0.4, 1.2, 0.1}, {0.45, 0.05, 0.45}}) {
		na := shadow_ndc(a.view_proj, p)
		nb := shadow_ndc(b.view_proj, rotate_dir(turn, p))
		for axis in 0 ..< 3 {
			testing.expectf(
				t,
				abs(na[axis] - nb[axis]) < SHADOW_TEST_EPS,
				"%v: %v vs %v",
				p,
				na,
				nb,
			)
		}
	}
}

@(test)
test_shadow_frustum_skips_empty_box :: proc(t: ^testing.T) {
	// An empty box (min > max, a player with no primitives) adds nothing.
	empty := Aabb {
		min = {SDF_FAR, SDF_FAR, SDF_FAR},
		max = {-SDF_FAR, -SDF_FAR, -SDF_FAR},
	}
	dir := light_rig(Camera{orientation = {0, 0, 2.9}}).key
	a := shadow_frustum(TEST_BOXES[:1], dir)
	with_empty := [?]Aabb{TEST_BOXES[0], empty}
	b := shadow_frustum(with_empty[:], dir)
	testing.expect_value(t, a, b)
}

@(test)
test_shadow_coord :: proc(t: ^testing.T) {
	// The texture coordinate and reference depth of modern_shadow_lookup.glsl: NDC mapped to [0, 1], and the
	// reference clamped to the far plane, so a receiver beyond it is still shadowed by any caster in front.
	dir := light_rig(Camera{orientation = {0, 0, 2.9}}).key
	f := shadow_frustum(TEST_BOXES[:], dir)
	for c in corners(TEST_BOXES[0]) {
		uv, depth, inside := shadow_coord(f.view_proj, c)
		testing.expect(t, inside)
		testing.expect(t, uv.x >= -SHADOW_TEST_EPS && uv.x <= 1 + SHADOW_TEST_EPS)
		testing.expect(t, depth >= -SHADOW_TEST_EPS && depth <= 1 + SHADOW_TEST_EPS)
	}
	// Far below the boxes along the light: beyond the far plane, depth clamped to 1, still inside in xy.
	_, depth, inside := shadow_coord(f.view_proj, core.V3{0, 0.5, 0} - dir * 20)
	testing.expect(t, inside)
	testing.expect_value(t, depth, 1)
	// Far to the side: outside the map, so lit.
	_, _, inside = shadow_coord(f.view_proj, {40, 0, 0})
	testing.expect(t, !inside)
}

@(test)
test_shadow_front_faces :: proc(t: ^testing.T) {
	// Pass 2 culls back faces (gl.CullFace(BACK), GL's default CCW front face): a proxy face whose outward normal
	// points toward the light must project counter-clockwise (positive signed area in NDC xy), one facing away
	// clockwise. Holds only if the light basis is right-handed: `y = x × z` would flip every face (`x = z × helper`
	// would not: it negates x and y together, a half turn).
	box := TEST_BOXES[0]
	verts: [PROXY_BOX_VERTICES][3]f32
	proxy_box_vertices(box, verts[:])
	to64 :: proc(v: [3]f32) -> core.V3 {return {f64(v.x), f64(v.y), f64(v.z)}}
	dirs := [?]core.V3 {
		light_rig(Camera{orientation = {0.4, 0, 2.9}}).key,
		light_rig(Camera{orientation = {-2.5, 0, 2.9}}).key,
		{0, 1, 0},
	}
	for dir in dirs {
		f := shadow_frustum(TEST_BOXES[:], dir)
		toward, away := 0, 0
		for tri in 0 ..< PROXY_BOX_VERTICES / 3 {
			a, b, c := to64(verts[3 * tri]), to64(verts[3 * tri + 1]), to64(verts[3 * tri + 2])
			n := cross(b - a, c - a) // outward (CCW seen from outside)
			facing := n.x * dir.x + n.y * dir.y + n.z * dir.z
			if abs(facing) < SHADOW_TEST_EPS {continue} 	// edge-on to the light
			pa, pb, pc :=
				shadow_ndc(f.view_proj, a), shadow_ndc(f.view_proj, b), shadow_ndc(f.view_proj, c)
			area := (pb.x - pa.x) * (pc.y - pa.y) - (pb.y - pa.y) * (pc.x - pa.x)
			testing.expectf(
				t,
				(area > 0) == (facing > 0),
				"dir %v, triangle %d: area %v, facing %v",
				dir,
				tri,
				area,
				facing,
			)
			if facing > 0 {toward += 1} else {away += 1}
		}
		testing.expect(t, toward > 0 && away > 0)
	}
}
