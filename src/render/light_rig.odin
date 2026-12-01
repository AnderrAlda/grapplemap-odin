package render

import "app:core"

// Light_Rig holds the modern renderer's light directions: unit vectors in world space pointing **toward** each light
// (phase 4 spec, `light_rig.odin`).
Light_Rig :: struct {
	key:  core.V3,
	fill: core.V3,
	rim:  core.V3,
}

// FILL_DIR_VIEW and RIM_DIR_VIEW are fixed directions in view space (x right, y up, +z toward the viewer), normalised
// at run time with `normalize`. Fill: front-right and slightly up, opposite the key (front-left), so the side the key
// leaves dark is never black. Rim: from behind and above, to outline the silhouettes against the background.
FILL_DIR_VIEW :: core.V3{0.6, 0.3, 0.75}
RIM_DIR_VIEW :: core.V3{0.4, 0.6, -0.8}

// KEY_AZIMUTH_OFFSET is the key light's horizontal angle (radians) from the direction toward the viewer, to the
// viewer's left (the camera at yaw 0 looks along −z, so the key at offset 0 would sit right behind the viewer).
// SHADOW_ELEVATION is the key's fixed angle (radians) above the horizon; the key is also the shadow direction.
KEY_AZIMUTH_OFFSET :: core.PI / 6 // 30°
SHADOW_ELEVATION :: core.PI * 55 / 180 // 55°

// view_to_world is the rotation `Yᵀ(yaw)·Xᵀ(pitch)` that takes a view-space vector to world space: `model_view`'s
// rotation is `X(pitch)·Y(yaw)` (`camera.odin`), and the transpose of a rotation is its inverse (`xrot(−a)`).
@(private)
view_to_world :: proc(cam: Camera) -> M {
	return mat_mul(yrot(-cam.orientation.x), xrot(-cam.orientation.y))
}

// rotate_dir applies the rotation part of `m` to the direction `v`.
@(private)
rotate_dir :: proc(m: M, v: core.V3) -> core.V3 {
	return {
		m[0] * v.x + m[4] * v.y + m[8] * v.z,
		m[1] * v.x + m[5] * v.y + m[9] * v.z,
		m[2] * v.x + m[6] * v.y + m[10] * v.z,
	}
}

// key_dir_yaw0 is the key's direction when the camera's yaw is 0: `KEY_AZIMUTH_OFFSET` from +z (toward the viewer)
// to −x (the viewer's left), elevation `SHADOW_ELEVATION`. Unit length by construction.
@(private)
key_dir_yaw0 :: proc() -> core.V3 {
	ce := core.cr_cos(SHADOW_ELEVATION)
	return {
		-ce * core.cr_sin(KEY_AZIMUTH_OFFSET),
		core.cr_sin(SHADOW_ELEVATION),
		ce * core.cr_cos(KEY_AZIMUTH_OFFSET),
	}
}

// light_rig gives the rig for `cam`. Fill and rim turn with the full view (yaw and pitch); the key turns with the yaw
// only, so the shadow it casts stays on the mat whatever the pitch. Zoom and offset never change a direction.
light_rig :: proc(cam: Camera) -> Light_Rig {
	v := view_to_world(cam)
	return Light_Rig {
		key = rotate_dir(yrot(-cam.orientation.x), key_dir_yaw0()),
		fill = rotate_dir(v, normalize(FILL_DIR_VIEW)),
		rim = rotate_dir(v, normalize(RIM_DIR_VIEW)),
	}
}

// light_rig_shadow_dir is the shadow map's direction (toward the light): the rig's key, from the same formula.
light_rig_shadow_dir :: proc(cam: Camera) -> core.V3 {
	return light_rig(cam).key
}
