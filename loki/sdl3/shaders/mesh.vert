#version 450
// loki/sdl3 built-in mesh shader (sdl:g3d). Vertex layout, 12 floats:
//   position xyz, normal xyz, uv, color rgba
// SDL_GPU SPIR-V bindings: vertex uniforms live in set 1.

layout(location = 0) in vec3 a_position;
layout(location = 1) in vec3 a_normal;
layout(location = 2) in vec2 a_uv;
layout(location = 3) in vec4 a_color;

layout(set = 1, binding = 0) uniform Object {
    mat4 mvp;
    mat4 model;
    mat4 normal_matrix; // inverse-transpose of model (upper 3x3 used)
} object;

layout(location = 0) out vec3 v_world;
layout(location = 1) out vec3 v_normal;
layout(location = 2) out vec2 v_uv;
layout(location = 3) out vec4 v_color;

void main() {
    vec4 world = object.model * vec4(a_position, 1.0);
    v_world = world.xyz;
    v_normal = mat3(object.normal_matrix) * a_normal;
    v_uv = a_uv;
    v_color = a_color;
    gl_Position = object.mvp * vec4(a_position, 1.0);
}
