#version 330
// Modern renderer, pass 2: one player's proxy box seen from the light, into the shadow map (ADR 0008 d5). The vertex
// shader is modern_body.vs with `mvp` = the light's view-projection (Shadow_Frustum.view_proj); the SDF and the box
// (`sceneDist`, `rayBox`) are modern_sdf.glsl. Front faces only: the light is orthographic, so a front face is where
// the ray along `shadowRay` enters the box. The fragment marches the player's SDF to the exit and writes the hit's
// light depth; a miss is discarded. No colour attachment, no antialiasing.

in vec3 vWorld; // a front face of the proxy box: the ray's entry

uniform mat4 mvp;
uniform vec3 shadowRay; // unit, from the light into the scene (−light_rig_shadow_dir)

void main() {
    vec2 span = rayBox(vWorld, shadowRay);
    float t = max(span.x, 0.0);
    bool hit = false;
    for (int i = 0; i < MAX_STEPS; i++) {
        float d = sceneDist(vWorld + shadowRay * t);
        if (d < HIT_EPS) {
            hit = true;
            break;
        }
        t += d * SLAB_STEP_SCALE;
        if (t > span.y) break;
    }
    if (!hit) discard;
    vec4 clip = mvp * vec4(vWorld + shadowRay * t, 1.0); // orthographic: w = 1
    gl_FragDepth = (gl_DepthRange.diff * clip.z / clip.w + gl_DepthRange.near + gl_DepthRange.far) * 0.5;
}
