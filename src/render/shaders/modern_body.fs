#version 330
// Modern renderer, pass 4: raymarch one player's SDF inside its proxy box (ADR 0008 d1-d4, d7, d8). The distance is
// `sdf_eval`'s formula (src/render/sdf.odin), read from `sdf_pack`'s data texture; the ray entry is
// `ray_box_entry` + `march_start`, the edge alpha `aa_coverage` and the depth `frag_depth` (src/render/modern.odin),
// their CPU mirrors.

in vec3 vWorld; // a back face of the proxy box: the ray's exit side

uniform sampler2D sdfData;
uniform int player;
uniform vec3 eye;
uniform vec3 camForward;
uniform vec3 boxMin;
uniform vec3 boxMax;
uniform mat4 mvp;
uniform vec3 keyDir; // unit, toward the light (light_rig)
uniform vec3 fillDir;
uniform vec3 rimDir;
uniform vec4 lightStrength; // key, fill, rim, ambient (Theme)
uniform int aa; // 1 = alpha-to-coverage edges (window with MSAA), 0 = every miss discarded (offscreen; ADR 0008 d8)
uniform float pixelScale; // pixel footprint per metre (pixel_footprint_scale), times t along the ray

out vec4 fragColor;

vec4 primTexel(int slot, int k) {
    return texelFetch(sdfData, ivec2(k, player * SDF_PRIMS_PER_PLAYER + slot), 0);
}

float dot2(vec3 v) {
    return dot(v, v);
}

// sd_round_cone of sdf.odin (Inigo Quilez, "Round cone - exact").
float sdRoundCone(vec3 p, vec3 a, vec3 b, float r1, float r2) {
    vec3 ba = b - a;
    float l2 = dot(ba, ba);
    float rr = r1 - r2;
    float a2 = l2 - rr * rr;
    float il2 = 1.0 / l2;
    vec3 pa = p - a;
    float y = dot(pa, ba);
    float z = y - l2;
    float x2 = dot2(pa * l2 - ba * y);
    float y2 = y * y * l2;
    float z2 = z * z * l2;
    float k = sign(rr) * rr * rr * x2;
    if (sign(z) * a2 * z2 > k) return sqrt(x2 + z2) * il2 - r2;
    if (sign(y) * a2 * y2 < k) return sqrt(x2 + y2) * il2 - r1;
    return (sqrt(x2 * a2 * il2) + y * rr) * il2 - r1;
}

// |p − q| − r(q), q the point of segment ab closest to p (closest_on_segment of sdf.odin).
float sdEdge(vec3 p, vec3 a, vec3 b, float ra, float rb) {
    vec3 ab = b - a;
    float l2 = dot(ab, ab);
    float t = l2 == 0.0 ? 0.0 : clamp(dot(p - a, ab) / l2, 0.0, 1.0);
    return length(p - (a + ab * t)) - mix(ra, rb, t);
}

// sd_slab of sdf.odin: d_tri(p) − r(q) with Ericson's closest point; a degenerate triangle is its three edges.
float sdSlab(vec3 p, vec3 a, vec3 b, vec3 c, vec3 r) {
    vec3 ab = b - a;
    vec3 ac = c - a;
    if (dot2(cross(ab, ac)) == 0.0) {
        return min(min(sdEdge(p, a, b, r.x, r.y), sdEdge(p, b, c, r.y, r.z)), sdEdge(p, c, a, r.z, r.x));
    }
    vec3 ap = p - a;
    float d1 = dot(ab, ap);
    float d2 = dot(ac, ap);
    vec3 bp = p - b;
    float d3 = dot(ab, bp);
    float d4 = dot(ac, bp);
    vec3 cp = p - c;
    float d5 = dot(ab, cp);
    float d6 = dot(ac, cp);
    float vc = d1 * d4 - d3 * d2;
    float vb = d5 * d2 - d1 * d6;
    float va = d3 * d6 - d5 * d4;
    vec3 w;
    if (d1 <= 0.0 && d2 <= 0.0) {
        w = vec3(1.0, 0.0, 0.0);
    } else if (d3 >= 0.0 && d4 <= d3) {
        w = vec3(0.0, 1.0, 0.0);
    } else if (vc <= 0.0 && d1 >= 0.0 && d3 <= 0.0) {
        float v = d1 / (d1 - d3);
        w = vec3(1.0 - v, v, 0.0);
    } else if (d6 >= 0.0 && d5 <= d6) {
        w = vec3(0.0, 0.0, 1.0);
    } else if (vb <= 0.0 && d2 >= 0.0 && d6 <= 0.0) {
        float v = d2 / (d2 - d6);
        w = vec3(1.0 - v, 0.0, v);
    } else if (va <= 0.0 && (d4 - d3) >= 0.0 && (d5 - d6) >= 0.0) {
        float v = (d4 - d3) / ((d4 - d3) + (d5 - d6));
        w = vec3(0.0, 1.0 - v, v);
    } else {
        float denom = 1.0 / (va + vb + vc);
        float v = vb * denom;
        float u = vc * denom;
        w = vec3(1.0 - v - u, v, u);
    }
    vec3 q = a * w.x + b * w.y + c * w.z;
    return length(p - q) - dot(r, w);
}

// smin_poly of sdf.odin.
float sminPoly(float a, float b, float k) {
    float h = max(k - abs(a - b), 0.0) / k;
    return min(a, b) - h * h * k * 0.25;
}

// The player's distance at p (sdf_eval): min(smin(Torso, Attached), Other). `color` = the nearest primitive's.
float sceneDist(vec3 p, out vec3 color) {
    float groups[SDF_GROUP_COUNT];
    for (int g = 0; g < SDF_GROUP_COUNT; g++) groups[g] = SDF_FAR;
    float nearest = SDF_FAR;
    color = vec3(0.0);
    for (int i = 0; i < SDF_PRIMS_PER_PLAYER; i++) {
        vec4 t0 = primTexel(i, 0);
        vec4 t1 = primTexel(i, 1);
        vec4 t2 = primTexel(i, 2);
        vec4 ct = primTexel(i, SDF_TEXEL_COLOR_TAG);
        int tag = int(ct.w);
        int kind = tag % SDF_TAG_KINDS;
        int group = tag / SDF_TAG_KINDS;
        float d;
        if (kind == SDF_KIND_ROUND_CONE) {
            d = sdRoundCone(p, t0.xyz, t1.xyz, t0.w, t1.w);
        } else if (kind == SDF_KIND_SLAB) {
            d = sdSlab(p, t0.xyz, t1.xyz, t2.xyz, vec3(t0.w, t1.w, t2.w));
        } else {
            d = length(p - t0.xyz) - t0.w; // sphere; a padding slot (r0 = −SDF_FAR) is never the nearest
        }
        groups[group] = min(groups[group], d);
        if (d < nearest) {
            nearest = d;
            color = ct.rgb;
        }
    }
    return min(sminPoly(groups[SDF_GROUP_TORSO], groups[SDF_GROUP_ATTACHED], SMOOTH_K), groups[SDF_GROUP_OTHER]);
}

float sceneDist(vec3 p) {
    vec3 unused;
    return sceneDist(p, unused);
}

// Tetrahedron gradient: four evaluations at ±NORMAL_EPS.
vec3 sceneNormal(vec3 p) {
    vec2 k = vec2(1.0, -1.0);
    return normalize(k.xyy * sceneDist(p + k.xyy * NORMAL_EPS) + k.yyx * sceneDist(p + k.yyx * NORMAL_EPS) +
                     k.yxy * sceneDist(p + k.yxy * NORMAL_EPS) + k.xxx * sceneDist(p + k.xxx * NORMAL_EPS));
}

// One axis of ray_box_entry (modern.odin): narrows `span` (t_enter, t_exit) to the slab [lo, hi]; a ray parallel to
// the slab and outside it misses (t_exit < 0 ≤ max(t_enter, 0)).
vec2 raySlab(vec2 span, float o, float d, float lo, float hi) {
    if (d == 0.0) return (o < lo || o > hi) ? vec2(0.0, -1.0) : span;
    float a = (lo - o) / d;
    float b = (hi - o) / d;
    return vec2(max(span.x, min(a, b)), min(span.y, max(a, b)));
}

// ray_box_entry of modern.odin: (t_enter, t_exit); t_exit < max(t_enter, 0) is a miss.
vec2 rayBox(vec3 o, vec3 d) {
    vec2 span = vec2(-SDF_FAR, SDF_FAR);
    span = raySlab(span, o.x, d.x, boxMin.x, boxMax.x);
    span = raySlab(span, o.y, d.y, boxMin.y, boxMax.y);
    return raySlab(span, o.z, d.z, boxMin.z, boxMax.z);
}

void main() {
    vec3 rd = normalize(vWorld - eye);
    vec2 span = rayBox(eye, rd);
    if (span.y < max(span.x, 0.0)) discard;
    // march_start; dot(rd, camForward) > 0 for any ray through a rasterised fragment, as its CPU mirror needs.
    float t = max(span.x, CAMERA_NEAR / dot(rd, camForward));
    bool hit = false;
    float closest = SDF_FAR; // smallest d / pixel footprint along the ray, and where (aa_coverage)
    float tClosest = t;
    for (int i = 0; i < MAX_STEPS; i++) {
        float d = sceneDist(eye + rd * t);
        if (d < HIT_EPS) {
            hit = true;
            break;
        }
        float ratio = d / (t * pixelScale);
        if (ratio < closest) {
            closest = ratio;
            tClosest = t;
        }
        t += d * SLAB_STEP_SCALE;
        if (t > span.y) break;
    }
    // ADR 0008 d4 (no convergence = miss) and d8: offscreen has no coverage, so a near miss is a miss; with aa, a miss
    // within one footprint is drawn at its closest point with alpha 1 − closest (aa_coverage).
    float alpha = 1.0;
    if (!hit) {
        if (aa == 0 || closest >= 1.0) discard;
        alpha = 1.0 - max(closest, 0.0);
        t = tClosest;
    }

    vec3 p = eye + rd * t;
    vec3 base;
    sceneDist(p, base);
    vec3 n = sceneNormal(p);
    float diffuse = lightStrength.w + lightStrength.x * max(dot(n, keyDir), 0.0) +
                    lightStrength.y * max(dot(n, fillDir), 0.0);
    // Clamped: f32 can give n·v slightly above 1, and pow of a negative base is undefined (NaN on some drivers).
    float rim = lightStrength.z * pow(clamp(1.0 - dot(n, -rd), 0.0, 1.0), RIM_POWER) * max(dot(n, rimDir), 0.0);
    fragColor = vec4(base * diffuse + vec3(rim), alpha);

    vec4 clip = mvp * vec4(p, 1.0); // frag_depth, under the current depth range
    gl_FragDepth = (gl_DepthRange.diff * clip.z / clip.w + gl_DepthRange.near + gl_DepthRange.far) * 0.5;
}
