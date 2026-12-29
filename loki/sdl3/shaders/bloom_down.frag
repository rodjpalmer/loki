#version 450
// loki/sdl3: half the size, and at first only what is bright (sdl:effects)
layout(location = 0) in vec2 v_uv;
layout(set = 2, binding = 0) uniform sampler2D u_from;
layout(set = 3, binding = 0) uniform Step { vec4 v; } step_;   // xy: a pixel of u_from, z: threshold (below 0: none)
layout(location = 0) out vec4 out_color;

vec3 take(vec2 d) {
    vec3 c = texture(u_from, v_uv + d * step_.v.xy).rgb;
    if (step_.v.z < 0.0) return c;
    float bright = max(c.r, max(c.g, c.b));
    float t = step_.v.z;
    return c * smoothstep(t, t + max(1.0 - t, 0.05), bright);
}

void main() {
    vec3 c = take(vec2(0)) * 4.0 + take(vec2(-1, -1)) + take(vec2(1, -1)) + take(vec2(-1, 1)) + take(vec2(1, 1));
    out_color = vec4(c / 8.0, 1.0);
}
