#version 330
// Modern renderer, pass 3: procedural tatami (phase 4 spec, `modern.odin`). Tiles of TATAMI_TILE_L (x) by
// TATAMI_TILE_W (z) in rows offset by half a tile (mat_seam_distance of modern.odin), seams of TATAMI_SEAM_WIDTH
// antialiased with fwidth, lit with the up normal by the key (times the shadow map's `shadowFactor`, from
// modern_shadow_lookup.glsl inserted by `modern_shader_source`) and the ambient (times the players' contact AO,
// `aoFactor` of modern_ao.glsl), and faded over MAT_EDGE_FALLOFF into the background gradient's colour at the same
// screen row (mat_edge_fade), so the border never shows.

in vec2 vGround; // world (x, z)

uniform vec3 keyDir; // unit, toward the light (light_rig)
uniform vec4 lightStrength; // key, fill, rim, ambient (Theme)
uniform vec3 matColor;
uniform vec3 seamColor;
uniform vec3 backgroundTop;
uniform vec3 backgroundBottom;
uniform vec2 viewportRows; // the viewport's first row and height in pixels (pass 1's gradient spans it)

out vec4 fragColor;

// mat_seam_distance of modern.odin: distance from the point to the nearest seam across x (the row's tile ends) and
// across z (the row borders); odd rows are shifted by half a tile.
vec2 seamDistance(vec2 g) {
    float row = floor(g.y / TATAMI_TILE_W);
    vec2 local = vec2(g.x + mod(row, 2.0) * TATAMI_TILE_L * 0.5, g.y);
    vec2 period = vec2(TATAMI_TILE_L, TATAMI_TILE_W);
    return abs(local - period * round(local / period));
}

// Seam coverage per axis, with a ramp one pixel footprint `fw` wide at each edge. A seam thinner than a pixel is drawn
// one pixel wide with its contrast scaled by its width over the pixel's, so its integral stays TATAMI_SEAM_WIDTH and
// far seams fade out instead of aliasing (Ben Golus, "The Best Darn Grid Shader (Yet)", 2023).
vec2 seamCoverage(vec2 d, vec2 fw) {
    vec2 halfWidth = vec2(TATAMI_SEAM_WIDTH * 0.5);
    // Edge-on (fw = 0 on an axis) smoothstep's edges would meet, which GLSL leaves undefined: keep a minimum footprint.
    vec2 halfPixel = max(fw, vec2(MAT_MIN_FOOTPRINT)) * 0.5;
    vec2 drawn = max(halfWidth, halfPixel);
    return (1.0 - smoothstep(drawn - halfPixel, drawn + halfPixel, d)) * (halfWidth / drawn);
}

void main() {
    vec2 cover = seamCoverage(seamDistance(vGround), fwidth(vGround));
    vec3 albedo = mix(matColor, seamColor, max(cover.x, cover.y));
    // The normal is +y, so n·L is keyDir.y; the shadow darkens the key only.
    vec3 up = vec3(0.0, 1.0, 0.0);
    float shadow = shadowFactor(vec3(vGround.x, 0.0, vGround.y), up, keyDir);
    // The players' contact AO darkens the ambient only (the mat has no fill term).
    float ao = aoFactor(vec3(vGround.x, 0.0, vGround.y), up);
    vec3 lit = albedo * (lightStrength.w * ao + lightStrength.x * max(keyDir.y, 0.0) * shadow);

    // mat_edge_fade, blending into pass 1's colour at this row so the mat's border is invisible.
    float edge = MAT_HALF_SIZE - max(abs(vGround.x), abs(vGround.y));
    float fade = smoothstep(0.0, MAT_EDGE_FALLOFF, edge);
    float height = clamp((gl_FragCoord.y - viewportRows.x) / viewportRows.y, 0.0, 1.0);
    vec3 background = mix(backgroundBottom, backgroundTop, height);
    fragColor = vec4(mix(background, lit, fade), 1.0);
}
