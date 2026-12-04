#version 330
// Modern renderer, passes 4 and 5 (the ghost, `ghost` = 1; ADR 0008 d10): raymarch one player's SDF inside its proxy
// box (ADR 0008 d1-d4, d7, d8). The distance is `sdf_eval`'s formula (src/render/sdf.odin), read from `sdf_pack`'s
// data texture; the ray entry is `ray_box_entry` + `march_start`, the edge alpha `aa_coverage`, the ghost's alpha
// `ghost_alpha` and the depth `frag_depth` (src/render/modern.odin), their CPU mirrors. The SDF and its box
// (`sceneDist`, `sceneNormal`, `rayBox`; uniforms `player`, `boxMin`, `boxMax`) are modern_sdf.glsl over
// modern_sdf_data.glsl (`sdfData`), the shadow lookup (`shadowFactor`) modern_shadow_lookup.glsl and the AO over both
// players (`aoFactor`) modern_ao.glsl, all inserted by `modern_shader_source` after the #define block.

in vec3 vWorld; // a back face of the proxy box: the ray's exit side

uniform vec3 eye;
uniform vec3 camForward;
uniform mat4 mvp;
uniform vec3 keyDir; // unit, toward the light (light_rig)
uniform vec3 fillDir;
uniform vec3 rimDir;
uniform vec4 lightStrength; // key, fill, rim, ambient (Theme)
uniform int aa; // 1 = alpha-to-coverage edges (window with MSAA), 0 = every miss discarded (offscreen; ADR 0008 d8)
uniform float pixelScale; // pixel footprint per metre (pixel_footprint_scale), times t along the ray
uniform float hitFootprint; // march_settings: 0 = hit at HIT_EPS; relaxed, a fraction of the pixel footprint
uniform int ghost; // 1 = pass 5: this player is the ghost, its alpha is ghost_alpha (blended, no alpha-to-coverage)

out vec4 fragColor;

void main() {
    vec3 rd = normalize(vWorld - eye);
    vec2 span = rayBox(eye, rd);
    if (span.y < max(span.x, 0.0)) discard;
    // march_start; dot(rd, camForward) > 0 for any ray through a rasterised fragment, as its CPU mirror needs.
    float t = max(span.x, CAMERA_NEAR / dot(rd, camForward));
    bool hit = false;
    float closest = SDF_FAR; // smallest d / pixel footprint along the ray, and where (aa_coverage)
    float tClosest = t;
    vec3 base; // the nearest primitive's colour at the last evaluated point: the hit's, on a hit
    float omega = marchOmega; // march_sdf, its CPU mirror (plus the AA bookkeeping)
    float prevD = 0.0;
    float stepLen = 0.0;
    for (int i = 0; i < MAX_STEPS; i++) {
        float d = sceneDist(eye + rd * t, base);
        if (marchRejects(d, prevD, stepLen, omega)) {
            t += prevD * SLAB_STEP_SCALE - stepLen;
            stepLen = prevD * SLAB_STEP_SCALE;
            omega = 1.0;
            continue;
        }
        if (d < max(HIT_EPS, hitFootprint * t * pixelScale)) { // march_hit_eps
            hit = true;
            break;
        }
        float ratio = d / (t * pixelScale);
        if (ratio < closest) {
            closest = ratio;
            tClosest = t;
        }
        float tPrev = t;
        stepLen = d * SLAB_STEP_SCALE * omega;
        prevD = d;
        t += stepLen;
        if (t > span.y && (omega <= 1.0 || tPrev + d * SLAB_STEP_SCALE > span.y)) break;
    }
    // ADR 0008 d4 (no convergence = miss) and d8: offscreen has no coverage, so a near miss is a miss; with aa, a miss
    // within one footprint is drawn at its closest point with alpha 1 − closest (aa_coverage).
    float alpha = 1.0;
    if (!hit) {
        if (aa == 0 || closest >= 1.0) discard;
        alpha = 1.0 - max(closest, 0.0);
        t = tClosest;
        sceneDist(eye + rd * t, base); // the colour at the closest point, not the last step's
    }

    vec3 p = eye + rd * t;
    vec3 n = sceneNormal(p);
    // The shadow darkens the key only: fill, rim and ambient are not the shadow's light.
    float key = lightStrength.x * max(dot(n, keyDir), 0.0) * shadowFactor(p, n, keyDir);
    // AO darkens the ambient and the fill (the sky-like lights), not the key or the rim.
    float ao = aoFactor(p, n);
    float diffuse = (lightStrength.w + lightStrength.y * max(dot(n, fillDir), 0.0)) * ao + key;
    // Clamped: f32 can give n·v slightly above 1, and pow of a negative base is undefined (NaN on some drivers).
    float facing = clamp(1.0 - dot(n, -rd), 0.0, 1.0);
    float rim = lightStrength.z * pow(facing, RIM_POWER) * max(dot(n, rimDir), 0.0);
    // ghost_alpha: the coverage (1 on a hit) times the ghost's alpha, brighter toward the silhouette (fresnel).
    if (ghost == 1) alpha *= min(GHOST_ALPHA + GHOST_FRESNEL_STRENGTH * pow(facing, GHOST_FRESNEL_POWER), 1.0);
    fragColor = vec4(base * diffuse + vec3(rim), alpha);

    vec4 clip = mvp * vec4(p, 1.0); // frag_depth, under the current depth range
    gl_FragDepth = (gl_DepthRange.diff * clip.z / clip.w + gl_DepthRange.near + gl_DepthRange.far) * 0.5;
}
