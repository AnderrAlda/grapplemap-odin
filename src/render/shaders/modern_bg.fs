#version 330
// Modern renderer, pass 1: vertical gradient from backgroundBottom to backgroundTop (the theme's colours).

in float vHeight;

uniform vec3 backgroundTop;
uniform vec3 backgroundBottom;

out vec4 fragColor;

void main() {
    fragColor = vec4(mix(backgroundBottom, backgroundTop, clamp(vHeight, 0.0, 1.0)), 1.0);
}
