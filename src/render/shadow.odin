package render

import "app:core"
import "core:math"
import "core:math/linalg"

// Shadow map of the modern renderer (pass 2; ADR 0008 d5, phase 4 spec): the CPU side, in f64 and unit-tested. The
// light is orthographic along the key (`light_rig_shadow_dir`), its frustum fitted each frame to both players' proxy
// boxes (`sdf_player_bounds`), not to the mat, so the texel size does not depend on where the players stand.

// SHADOW_MAP_SIZE is the depth texture's side in texels: one named constant, so the render bench (#239) can change
// it. The pass's cost is its covered texels (each marches the SDF; the step count barely matters), so it scales with
// SHADOW_MAP_SIZE². Measured under Xvfb/llvmpipe (`--show t337 --frames 30`, 1280×720, debug): main 36.8 s, 1024²
// 108 s, 512² 55 s (#237 PR 2). At a frustum of ~2.5 m a 512² texel is ~5 mm, hidden by the PCF; 1024² looked the
// same in `--image p96` at 1600×1200.
SHADOW_MAP_SIZE :: 512

// SHADOW_MIN_EXTENT (m) is the smallest side of the frustum on each axis: a tiny or flat box still gets a usable
// depth range and texels no smaller than SHADOW_MIN_EXTENT / SHADOW_MAP_SIZE.
@(private)
SHADOW_MIN_EXTENT :: 0.5

// SHADOW_VERTICAL_COS: when the light is within this cosine of vertical, the light basis takes world +z as its
// helper axis instead of world +y (whose cross product with the light would vanish). The rig's key sits at
// SHADOW_ELEVATION (55°, cos to vertical ≈ 0.82), so it always uses +y and the basis turns with the yaw.
@(private)
SHADOW_VERTICAL_COS :: 0.99

// Shadow_Frustum is the light's orthographic view-projection (world → NDC; `M` column-major as `camera.odin`), the
// frustum's side on each light axis (x, y: the square the map covers; z: the depth range) and the world size of a
// texel (`extent.x / SHADOW_MAP_SIZE`).
@(private)
Shadow_Frustum :: struct {
	view_proj: M,
	extent:    core.V3,
	texel:     f64,
}

// shadow_frustum fits the light's frustum to `boxes` (empty boxes, min > max, are skipped) for the light direction
// `dir` (unit, toward the light). Light space: +z toward the light, x = helper × z normalised, y = z × x. The 8
// corners of each box are projected onto that basis; x and y take a square of side max(width, height,
// SHADOW_MIN_EXTENT) around their centre, z its range grown to SHADOW_MIN_EXTENT around its centre. NDC z is −1 at the
// side nearest the light (depth 0) and +1 at the farthest.
@(private)
shadow_frustum :: proc(boxes: []Aabb, dir: core.V3) -> Shadow_Frustum {
	helper := core.V3{0, 1, 0}
	if abs(dir.y) > SHADOW_VERTICAL_COS {
		helper = {0, 0, 1}
	}
	z := normalize(dir)
	x := normalize(cross(helper, z))
	y := cross(z, x)
	lo := core.V3{SDF_FAR, SDF_FAR, SDF_FAR}
	hi := -lo
	for box in boxes {
		if box.min.x > box.max.x || box.min.y > box.max.y || box.min.z > box.max.z {
			continue
		}
		for i in 0 ..< 8 {
			c: core.V3
			for axis in 0 ..< 3 {
				c[axis] = i & (1 << uint(axis)) != 0 ? box.max[axis] : box.min[axis]
			}
			l := core.V3{linalg.dot(x, c), linalg.dot(y, c), linalg.dot(z, c)}
			for axis in 0 ..< 3 {
				lo[axis] = min(lo[axis], l[axis])
				hi[axis] = max(hi[axis], l[axis])
			}
		}
	}
	if lo.x > hi.x {
		lo, hi = {}, {} // no box: any frustum, centred on the origin
	}
	centre := (lo + hi) / 2
	side := max(hi.x - lo.x, hi.y - lo.y, SHADOW_MIN_EXTENT)
	extent := core.V3{side, side, max(hi.z - lo.z, SHADOW_MIN_EXTENT)}

	// Rows: ndc.x = 2·(x·p − centre.x)/side, ndc.y likewise, ndc.z = −2·(z·p − centre.z)/extent.z.
	f := Shadow_Frustum {
		extent = extent,
		texel  = side / SHADOW_MAP_SIZE,
	}
	rows := [3]core.V3{x * (2 / side), y * (2 / side), z * (-2 / extent.z)}
	offsets := core.V3{-2 * centre.x / side, -2 * centre.y / side, 2 * centre.z / extent.z}
	for r in 0 ..< 3 {
		for col in 0 ..< 3 {
			f.view_proj[4 * col + r] = rows[r][col]
		}
		f.view_proj[12 + r] = offsets[r]
	}
	f.view_proj[15] = 1
	return f
}

// shadow_ndc maps the world point `p` by the light's `view_proj` (orthographic, so w = 1).
@(private)
shadow_ndc :: proc(view_proj: M, p: core.V3) -> core.V3 {
	m := view_proj
	v := core.V3 {
		m[0] * p.x + m[4] * p.y + m[8] * p.z + m[12],
		m[1] * p.x + m[5] * p.y + m[9] * p.z + m[13],
		m[2] * p.x + m[6] * p.y + m[10] * p.z + m[14],
	}
	w := m[3] * p.x + m[7] * p.y + m[11] * p.z + m[15]
	return v / w
}

// shadow_coord mirrors modern_shadow_lookup.glsl's `shadowFactor` after its receiver offset (`p` is the point already
// moved by SHADOW_BIAS and SHADOW_NORMAL_OFFSET): the map's texture coordinate `uv` and the reference depth, both NDC
// mapped to [0, 1]. `inside` = false off the map's square (lit). The depth is
// clamped to [0, 1]: a receiver beyond the far plane (the mat under a jumping player) compares as 1, so any caster
// between it and the light still shadows it, and one nearer than the near plane is never shadowed.
@(private)
shadow_coord :: proc(view_proj: M, p: core.V3) -> (uv: [2]f64, depth: f64, inside: bool) {
	ndc := shadow_ndc(view_proj, p)
	uv = {ndc.x * 0.5 + 0.5, ndc.y * 0.5 + 0.5}
	inside = uv.x >= 0 && uv.x <= 1 && uv.y >= 0 && uv.y <= 1
	depth = math.clamp(ndc.z * 0.5 + 0.5, 0, 1)
	return
}
