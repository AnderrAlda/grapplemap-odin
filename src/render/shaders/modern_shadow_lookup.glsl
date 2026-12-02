// Modern renderer: the shadow map lookup with PCF (ADR 0008 d5), shared by the mat (modern_mat.fs) and the bodies
// (modern_body.fs). No #version line: `modern_shader_source` inserts this chunk after the #define block. The
// coordinate is `shadow_coord` of src/render/shadow.odin, its CPU mirror.

// GLSL ES 3.00 (wasm, phase 7) has no default precision for sampler2DShadow: declare it `highp` there.
uniform sampler2DShadow shadowMap; // depth texture with GL_COMPARE_REF_TO_TEXTURE, LEQUAL, LINEAR (bilinear compare)
uniform mat4 shadowViewProj; // Shadow_Frustum.view_proj: world to the light's NDC

// How lit the world point `p` (unit normal `n`, `l` unit toward the light) is by the key: 1 = lit, 0 = in shadow.
// The receiver is offset by SHADOW_BIAS toward the light and SHADOW_NORMAL_OFFSET along its normal, so a surface does
// not shadow itself (acne). Off the map's square = lit; the reference depth is clamped to [0, 1], so a receiver beyond
// the far plane is still shadowed by a caster in front (shadow_coord). PCF: a (2·SHADOW_PCF_RADIUS + 1)² grid of
// texel-spaced taps, each a bilinear 2×2 compare.
float shadowFactor(vec3 p, vec3 n, vec3 l) {
    vec4 clip = shadowViewProj * vec4(p + l * SHADOW_BIAS + n * SHADOW_NORMAL_OFFSET, 1.0);
    vec3 ndc = clip.xyz / clip.w;
    vec2 uv = ndc.xy * 0.5 + 0.5;
    if (any(lessThan(uv, vec2(0.0))) || any(greaterThan(uv, vec2(1.0)))) return 1.0;
    float ref = clamp(ndc.z * 0.5 + 0.5, 0.0, 1.0);
    vec2 texel = 1.0 / vec2(textureSize(shadowMap, 0));
    float lit = 0.0;
    for (int y = -SHADOW_PCF_RADIUS; y <= SHADOW_PCF_RADIUS; y++) {
        for (int x = -SHADOW_PCF_RADIUS; x <= SHADOW_PCF_RADIUS; x++) {
            lit += texture(shadowMap, vec3(uv + vec2(x, y) * texel, ref));
        }
    }
    float side = float(2 * SHADOW_PCF_RADIUS + 1);
    return lit / (side * side);
}
