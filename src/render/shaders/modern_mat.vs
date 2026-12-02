#version 330
// Modern renderer, pass 3: the mat (phase 4 spec, `modern.odin`). The #define block from `modern_shader_source` is
// inserted after the #version line. One square of half-size MAT_HALF_SIZE at y = 0, centred on the origin, as two
// triangles from gl_VertexID (no vertex buffer), projected with the same mvp as the bodies so their depths agree.

uniform mat4 mvp;

out vec2 vGround; // world (x, z)

// (x, z) corners, CCW seen from +y: the top is the front face, so back-face culling hides the mat from below.
const vec2 CORNERS[MAT_VERTICES] = vec2[MAT_VERTICES](vec2(-1.0, -1.0), vec2(1.0, 1.0), vec2(1.0, -1.0),
                                                      vec2(-1.0, -1.0), vec2(-1.0, 1.0), vec2(1.0, 1.0));

void main() {
    vGround = CORNERS[gl_VertexID] * MAT_HALF_SIZE;
    gl_Position = mvp * vec4(vGround.x, 0.0, vGround.y, 1.0);
}
