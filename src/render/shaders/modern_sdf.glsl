// Modern renderer: one player's SDF and its proxy box from `sdf_pack`'s data texture (ADR 0008 d1-d3), shared by the
// body pass (modern_body.fs) and the shadow pass (modern_shadow.fs). No #version line: `modern_shader_source` inserts
// this chunk after the #define block and modern_sdf_data.glsl (`sdfTexel`), so `sceneDist` has one source of truth.
// Its CPU mirror is `sdf_eval_culled` (src/render/sdf.odin; `sdf_eval` is the unculled reference it equals).

uniform int player;
uniform vec3 boxMin; // the player's proxy box (sdf_player_bounds, grown by proxy_aa_margin in the body pass with aa)
uniform vec3 boxMax;
uniform float marchOmega; // march_settings: 1 = plain sphere tracing, MARCH_OMEGA = the relaxed march (#264, PR 3)

vec4 primTexel(int slot, int k) {
    return sdfTexel(player * SDF_PRIMS_PER_PLAYER + slot, k);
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

// One primitive's distance at p (sdf_prim_dist): texels 0-2 of its slot; t2 is read only for a slab.
float primDist(vec3 p, int kind, vec4 t0, vec4 t1, vec4 t2) {
    if (kind == SDF_KIND_ROUND_CONE) return sdRoundCone(p, t0.xyz, t1.xyz, t0.w, t1.w);
    if (kind == SDF_KIND_SLAB) return sdSlab(p, t0.xyz, t1.xyz, t2.xyz, vec3(t0.w, t1.w, t2.w));
    return length(p - t0.xyz) - t0.w; // sphere; a padding slot (r0 = −SDF_FAR) is never the nearest
}

// sminPoly per component.
vec4 sminPoly(vec4 a, vec4 b, float k) {
    vec4 h = max(k - abs(a - b), 0.0) / k;
    return min(a, b) - h * h * k * 0.25;
}

// Player `player`'s limb `limb` row (sdf_pack): texel SDF_LIMB_TEXEL_SPHERE = (centre, r), SDF_LIMB_TEXEL_RANGE =
// (first slot, end slot).
vec4 limbTexel(int limb, int k) {
    return sdfTexel(SDF_LIMB_ROW0 + player * SDF_LIMBS + limb, k);
}

// The player's distance at p (sdf_eval): min(smin(Torso, Attached), Other). `color` = the nearest primitive's.
// The limb cull of #264 (sdf_eval_culled, its CPU mirror, argues it exact): the limb whose sphere is nearest goes first,
// then each other limb unless its sphere's gap is ≥ the nearest distance so far + SMOOTH_K. A primitive that far
// changes neither a group's min, nor the smin between Torso and Attached, nor the nearest colour.
float sceneDist(vec3 p, out vec3 color) {
    float groups[SDF_GROUP_COUNT];
    for (int g = 0; g < SDF_GROUP_COUNT; g++) groups[g] = SDF_FAR;
    float gaps[SDF_LIMBS];
    int first = 0;
    for (int l = 0; l < SDF_LIMBS; l++) {
        vec4 sphere = limbTexel(l, SDF_LIMB_TEXEL_SPHERE);
        gaps[l] = length(p - sphere.xyz) - sphere.w;
        if (gaps[l] < gaps[first]) first = l;
    }
    float nearest = SDF_FAR;
    color = vec3(0.0);
    for (int k = 0; k < SDF_LIMBS; k++) {
        int limb = k == 0 ? first : (k <= first ? k - 1 : k); // sdf_limb_visit
        if (gaps[limb] >= nearest + SMOOTH_K) continue;
        vec4 range = limbTexel(limb, SDF_LIMB_TEXEL_RANGE);
        int end = int(range.y);
        for (int i = int(range.x); i < end; i++) {
            vec4 t0 = primTexel(i, 0);
            vec4 t1 = primTexel(i, 1);
            vec4 ct = primTexel(i, SDF_TEXEL_COLOR_TAG);
            int tag = int(ct.w);
            int kind = tag % SDF_TAG_KINDS;
            int group = tag / SDF_TAG_KINDS;
            vec4 t2 = kind == SDF_KIND_SLAB ? primTexel(i, 2) : vec4(0.0);
            float d = primDist(p, kind, t0, t1, t2);
            groups[group] = min(groups[group], d);
            if (d < nearest) {
                nearest = d;
                color = ct.rgb;
            }
        }
    }
    return min(sminPoly(groups[SDF_GROUP_TORSO], groups[SDF_GROUP_ATTACHED], SMOOTH_K), groups[SDF_GROUP_OTHER]);
}

float sceneDist(vec3 p) {
    vec3 unused;
    return sceneDist(p, unused);
}

// Tetrahedron gradient: sceneDist at the four p + NORMAL_EPS·k (k = (1,−1,−1), (−1,−1,1), (−1,1,−1), (1,1,1);
// NORMAL_TETRAHEDRON) in one pass over the primitives, so each slot's texels are read once for the four (#264, PR 3).
// Its CPU mirror is sdf_eval_normal_samples, which argues the shared cull exact: limbs in the order of their gap at p,
// a limb skipped when its gap at p minus NORMAL_REACH (≤ its gap at every sample) is ≥ the largest of the four
// running nearest distances + SMOOTH_K. Each component then equals sceneDist at its sample.
vec3 sceneNormal(vec3 p) {
    vec2 k = vec2(1.0, -1.0);
    vec3 o0 = k.xyy * NORMAL_EPS;
    vec3 o1 = k.yyx * NORMAL_EPS;
    vec3 o2 = k.yxy * NORMAL_EPS;
    vec3 o3 = k.xxx * NORMAL_EPS;
    vec4 groups[SDF_GROUP_COUNT];
    for (int g = 0; g < SDF_GROUP_COUNT; g++) groups[g] = vec4(SDF_FAR);
    float gaps[SDF_LIMBS];
    int first = 0;
    for (int l = 0; l < SDF_LIMBS; l++) {
        vec4 sphere = limbTexel(l, SDF_LIMB_TEXEL_SPHERE);
        gaps[l] = length(p - sphere.xyz) - sphere.w;
        if (gaps[l] < gaps[first]) first = l;
    }
    vec4 nearest = vec4(SDF_FAR);
    for (int n = 0; n < SDF_LIMBS; n++) {
        int limb = n == 0 ? first : (n <= first ? n - 1 : n); // sdf_limb_visit
        float farthest = max(max(nearest.x, nearest.y), max(nearest.z, nearest.w));
        if (gaps[limb] - NORMAL_REACH >= farthest + SMOOTH_K) continue;
        vec4 range = limbTexel(limb, SDF_LIMB_TEXEL_RANGE);
        int end = int(range.y);
        for (int i = int(range.x); i < end; i++) {
            vec4 t0 = primTexel(i, 0);
            vec4 t1 = primTexel(i, 1);
            int tag = int(primTexel(i, SDF_TEXEL_COLOR_TAG).w);
            int kind = tag % SDF_TAG_KINDS;
            int group = tag / SDF_TAG_KINDS;
            vec4 t2 = kind == SDF_KIND_SLAB ? primTexel(i, 2) : vec4(0.0);
            vec4 d = vec4(primDist(p + o0, kind, t0, t1, t2), primDist(p + o1, kind, t0, t1, t2),
                          primDist(p + o2, kind, t0, t1, t2), primDist(p + o3, kind, t0, t1, t2));
            groups[group] = min(groups[group], d);
            nearest = min(nearest, d);
        }
    }
    vec4 d = min(sminPoly(groups[SDF_GROUP_TORSO], groups[SDF_GROUP_ATTACHED], SMOOTH_K), groups[SDF_GROUP_OTHER]);
    return normalize(k.xyy * d.x + k.yyx * d.y + k.yxy * d.z + k.xxx * d.w);
}

// march_rejects of modern.odin: with marchOmega > 1, a point inside the body or whose safe sphere does not overlap the
// previous one along the ray is rejected, and the march takes the plain step from the previous point instead.
bool marchRejects(float d, float prevD, float stepLen, float omega) {
    return omega > 1.0 && (d < 0.0 || (d + prevD) * SLAB_STEP_SCALE < stepLen);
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
