// Modern renderer: analytic ambient occlusion from both players' primitives (phase 4 spec), shared by the mat
// (modern_mat.fs) and the bodies (modern_body.fs). No #version line: `modern_shader_source` inserts this chunk after
// the #define block and modern_sdf_data.glsl (`sdfTexel`). Its CPU mirror is src/render/ao.odin: `aoSphere` is
// `ao_sphere` (Inigo Quilez, "Sphere ambient occlusion", https://iquilezles.org/articles/sphereao/), a round cone
// occludes as `ao_cone_sphere`, a slab as its three corner spheres, and `aoVisibility` is `ao_visibility_culled`
// skipped outside `ao_bounds`.

uniform vec3 aoMin; // ao_bounds: both players' boxes grown by AO_MAX_DIST; outside it nothing occludes
uniform vec3 aoMax;

// ao_sphere: max(cos θ, 0)·(r/l)², clamped to 1, faded by the gap l − r over AO_MAX_DIST.
float aoSphere(vec3 p, vec3 n, vec3 centre, float r) {
    vec3 d = centre - p;
    float l = length(d);
    if (l == 0.0) return 1.0;
    float c = dot(n, d) / l;
    if (c <= 0.0) return 0.0;
    float q = r / l;
    return min(c * q * q, 1.0) * (1.0 - smoothstep(0.0, AO_MAX_DIST, l - r));
}

// ao_visibility_culled: the product of 1 − occlusion over every sphere of both players; 1 outside aoMin/aoMax. A limb
// whose bounding sphere (sdf_pack's limb rows) is AO_MAX_DIST or more away is skipped: its spheres would each give
// exactly 0 (#264). Padding slots (r0 = −SDF_FAR, sdf_pack) are skipped too.
float aoVisibility(vec3 p, vec3 n) {
    if (any(lessThan(p, aoMin)) || any(greaterThan(p, aoMax))) return 1.0;
    float v = 1.0;
    for (int pl = 0; pl < PLAYER_COUNT; pl++) {
        for (int limb = 0; limb < SDF_LIMBS; limb++) {
            int limbRow = SDF_LIMB_ROW0 + pl * SDF_LIMBS + limb;
            vec4 sphere = sdfTexel(limbRow, SDF_LIMB_TEXEL_SPHERE);
            if (length(p - sphere.xyz) - sphere.w >= AO_MAX_DIST) continue;
            vec4 range = sdfTexel(limbRow, SDF_LIMB_TEXEL_RANGE);
            int end = int(range.y);
            for (int i = int(range.x); i < end; i++) {
                int row = pl * SDF_PRIMS_PER_PLAYER + i;
                vec4 t0 = sdfTexel(row, 0);
                if (t0.w < 0.0) continue;
                int kind = int(sdfTexel(row, SDF_TEXEL_COLOR_TAG).w) % SDF_TAG_KINDS;
                if (kind == SDF_KIND_ROUND_CONE) {
                    vec4 t1 = sdfTexel(row, 1);
                    vec3 ab = t1.xyz - t0.xyz;
                    float l2 = dot(ab, ab);
                    float t = l2 == 0.0 ? 0.0 : clamp(dot(p - t0.xyz, ab) / l2, 0.0, 1.0); // ao_cone_sphere
                    v *= 1.0 - aoSphere(p, n, t0.xyz + ab * t, mix(t0.w, t1.w, t));
                } else if (kind == SDF_KIND_SLAB) {
                    for (int k = 0; k < SDF_TEXEL_POINTS; k++) {
                        vec4 corner = sdfTexel(row, k);
                        v *= 1.0 - aoSphere(p, n, corner.xyz, corner.w);
                    }
                } else {
                    v *= 1.0 - aoSphere(p, n, t0.xyz, t0.w);
                }
            }
        }
    }
    return v;
}

// ao_factor: what the ambient and fill terms are multiplied by.
float aoFactor(vec3 p, vec3 n) {
    return 1.0 - AO_STRENGTH * (1.0 - aoVisibility(p, n));
}
