#version 330
// Modern renderer, pass 4: one player's proxy box (ADR 0008 d4), drawn with front-face culling so only its back
// faces raster. The #define block from `modern_shader_source` is inserted after the #version line.

in vec3 vertexPosition; // world space (proxy_box_vertices)

uniform mat4 mvp;

out vec3 vWorld;

void main() {
    vWorld = vertexPosition;
    gl_Position = mvp * vec4(vertexPosition, 1.0);
}
