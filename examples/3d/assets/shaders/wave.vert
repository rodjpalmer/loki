#version 450
// A rippling surface: positions come in flat (y = 0) and are moved here.
// Compile:  glslc wave.vert -o wave.vert.spv   (or tools/shaders/compile)

layout(location = 0) in vec3 a_position;
layout(location = 1) in vec4 a_color;

// SDL_GPU: vertex uniform buffers are in set 1. std140: mat4, then a vec4.
layout(set = 1, binding = 0) uniform Uniforms {
    mat4 mvp;
    vec4 time;          // x: seconds
} u;

layout(location = 0) out vec4 v_color;

void main() {
    vec3 p = a_position;
    float t = u.time.x;
    float h = sin(p.x * 2.0 + t * 2.0) * 0.12 + cos(p.z * 2.6 + t * 1.4) * 0.12;
    p.y += h;
    v_color = vec4(a_color.rgb * (0.8 + h * 2.0), a_color.a);
    gl_Position = u.mvp * vec4(p, 1.0);
}
