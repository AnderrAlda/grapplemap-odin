#version 330
// Modern renderer, pass 2: one player's proxy box seen from the light, into the shadow map (ADR 0008 d5). The vertex
// shader is modern_body.vs with `mvp` = the light's view-projection (Shadow_Frustum.view_proj); the SDF and the box
// (`sceneDist`, `rayBox`) are modern_sdf.glsl. Front faces only: the light is orthographic, so a front face is where
// the ray along `shadowRay` enters the box. The fragment marches the player's SDF to the exit and writes the hit's
// light depth; a miss is discarded. No colour attachment, no antialiasing.

in vec3 vWorld; // a front face of the proxy box: the ray's entry

uniform mat4 mvp;
uniform vec3 shadowRay; // unit, from the light into the scene (−light_rig_shadow_dir)
uniform float hitEps; // shadow_hit_eps: HIT_EPS, or a fraction of a shadow map texel with the relaxed march

void main() {
    vec2 span = rayBox(vWorld, shadowRay);
    float t = max(span.x, 0.0);
    bool hit = false;
    float omega = marchOmega; // march_sdf, its CPU mirror
    float prevD = 0.0;
    float stepLen = 0.0;
    for (int i = 0; i < MAX_STEPS; i++) {
        float d = sceneDist(vWorld + shadowRay * t);
        if (marchRejects(d, prevD, stepLen, omega)) {
            t += prevD * SLAB_STEP_SCALE - stepLen;
            stepLen = prevD * SLAB_STEP_SCALE;
            omega = 1.0;
            continue;
        }
        if (d < hitEps) {
            hit = true;
            break;
        }
        float tPrev = t;
        stepLen = d * SLAB_STEP_SCALE * omega;
        prevD = d;
        t += stepLen;
        if (t > span.y && (omega <= 1.0 || tPrev + d * SLAB_STEP_SCALE > span.y)) break;
    }
    if (!hit) discard;
    vec4 clip = mvp * vec4(vWorld + shadowRay * t, 1.0); // orthographic: w = 1
    gl_FragDepth = (gl_DepthRange.diff * clip.z / clip.w + gl_DepthRange.near + gl_DepthRange.far) * 0.5;
}
