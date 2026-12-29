#version 450
// loki/sdl3: twice the size, softly; added to the next larger one (sdl:effects)
layout(location = 0) in vec2 v_uv;
layout(set = 2, binding = 0) uniform sampler2D u_from;
layout(set = 3, binding = 0) uniform Step { vec4 v; } step_;   // xy: a pixel of u_from, w: how much of it
layout(location = 0) out vec4 out_color;

void main() {
    vec2 d = step_.v.xy;
    vec3 c = texture(u_from, v_uv).rgb * 4.0;
    c += (texture(u_from, v_uv + vec2(d.x, 0)).rgb + texture(u_from, v_uv - vec2(d.x, 0)).rgb
        + texture(u_from, v_uv + vec2(0, d.y)).rgb + texture(u_from, v_uv - vec2(0, d.y)).rgb) * 2.0;
    c += texture(u_from, v_uv + d).rgb + texture(u_from, v_uv - d).rgb
       + texture(u_from, v_uv + vec2(d.x, -d.y)).rgb + texture(u_from, v_uv - vec2(d.x, -d.y)).rgb;
    out_color = vec4(c / 16.0, step_.v.w);
}
