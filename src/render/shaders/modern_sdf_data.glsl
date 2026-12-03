// Modern renderer: `sdf_pack`'s data texture (ADR 0008 d3), shared by the SDF (modern_sdf.glsl) and the AO
// (modern_ao.glsl). No #version line: `modern_shader_source` inserts this chunk after the #define block, before the
// chunks that read it. Row `pl·SDF_PRIMS_PER_PLAYER + slot` is player `pl`'s primitive `slot`; texel `k` of a row is
// texel `k` of that primitive in `sdf_pack`'s layout (k < SDF_TEXEL_POINTS: (p[k], r[k]); SDF_TEXEL_COLOR_TAG:
// (colour, tag)). Then, from row SDF_LIMB_ROW0, one row per limb and player (#264), `SDF_LIMB_ROW0 + pl·SDF_LIMBS +
// limb`: texel SDF_LIMB_TEXEL_SPHERE = (centre, r) of its bounding sphere, SDF_LIMB_TEXEL_RANGE = (first slot, end).

uniform sampler2D sdfData;

vec4 sdfTexel(int row, int k) {
    return texelFetch(sdfData, ivec2(k, row), 0);
}
