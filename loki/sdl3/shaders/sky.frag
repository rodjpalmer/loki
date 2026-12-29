#version 450
// loki/sdl3: the picture of the world around, behind everything (g3d.environment)
layout(location = 0) in vec2 v_uv;
layout(set = 2, binding = 0) uniform sampler2D u_environment;
layout(set = 3, binding = 0) uniform Sky {
    mat4 to_world;         // from the screen to a direction
    vec4 strength;         // x
} sky;
layout(location = 0) out vec4 out_color;

void main() {
    vec4 far = sky.to_world * vec4(v_uv.x * 2.0 - 1.0, 1.0 - v_uv.y * 2.0, 1.0, 1.0);
    vec3 d = normalize(far.xyz / far.w);
    vec2 uv = vec2(atan(d.z, d.x) / 6.2831853, clamp(acos(clamp(d.y, -1.0, 1.0)) / 3.1415927, 0.001, 0.999));
    out_color = vec4(textureLod(u_environment, uv, 0.0).rgb * sky.strength.x, 1.0);
}
