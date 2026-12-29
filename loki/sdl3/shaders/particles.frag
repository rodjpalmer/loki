#version 450
// loki/sdl3: a soft round spot (sdl:effects)
layout(location = 0) in vec2 v_at;
layout(location = 1) in vec4 v_color;
layout(location = 0) out vec4 out_color;

void main() {
    float away = 1.0 - clamp(dot(v_at, v_at), 0.0, 1.0);
    float a = v_color.a * away * away;
    if (a <= 0.002) discard;
    out_color = vec4(v_color.rgb, a);
}
