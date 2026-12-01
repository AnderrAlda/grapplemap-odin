#version 330
// Modern renderer, pass 1: gradient background (ADR 0008; phase 4 spec, `modern.odin`). The #define block from
// `modern_shader_source` is inserted after the #version line.
// One fullscreen triangle from gl_VertexID, no vertex buffer: NDC (-1,-1), (3,-1), (-1,3).

out float vHeight; // 0 at the bottom edge of the screen, 1 at the top

void main() {
    vec2 ndc = vec2(gl_VertexID == 1 ? 3.0 : -1.0, gl_VertexID == 2 ? 3.0 : -1.0);
    vHeight = (ndc.y + 1.0) * 0.5;
    gl_Position = vec4(ndc, 0.0, 1.0);
}
