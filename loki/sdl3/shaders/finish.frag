#version 450
// loki/sdl3: the last pass over a finished picture (sdl:effects)
layout(location = 0) in vec2 v_uv;
layout(set = 2, binding = 0) uniform sampler2D u_scene;
layout(set = 2, binding = 1) uniform sampler2D u_bloom;
layout(set = 3, binding = 0) uniform Finish {
    vec4 a;                // bloom, vignette, saturation, contrast
    vec4 b;                // aberration, grain, scanlines, wobble
    vec4 tint;             // rgb, a: time
    vec4 size;             // of the picture, in pixels
} f;
layout(location = 0) out vec4 out_color;

float noise(vec2 p) { return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453); }

void main() {
    vec2 uv = v_uv;
    float time = f.tint.a;
    if (f.b.w > 0.0) uv += vec2(sin(uv.y * 24.0 + time * 2.3), cos(uv.x * 19.0 + time * 1.9)) * f.b.w * 0.006;
    vec2 out_from = uv - 0.5;
    vec4 own = texture(u_scene, uv);
    vec3 c = own.rgb;
    if (f.b.x > 0.0) {
        vec2 d = out_from * f.b.x * 0.02;
        c.r = texture(u_scene, uv + d).r;
        c.b = texture(u_scene, uv - d).b;
    }
    if (f.a.x > 0.0) {
        vec3 light = texture(u_bloom, uv).rgb * f.a.x;
        c = c + light * (1.0 - 0.6 * clamp(c, 0.0, 1.0));   // bright places don't burn out
    }
    float grey = dot(c, vec3(0.2126, 0.7152, 0.0722));
    c = mix(vec3(grey), c, 1.0 + f.a.z);
    c = (c - 0.5) * (1.0 + f.a.w) + 0.5;
    c *= f.tint.rgb;
    c *= 1.0 - f.a.y * smoothstep(0.25, 0.85, length(out_from) * 1.1);
    if (f.b.z > 0.0) c *= 1.0 - f.b.z * 0.5 * (0.5 + 0.5 * cos(v_uv.y * f.size.y * 2.0943951));
    if (f.b.y > 0.0) c += (noise(floor(v_uv * f.size.xy) + fract(time * 7.13) * 100.0) - 0.5) * f.b.y * 0.2;
    out_color = vec4(clamp(c, 0.0, 1.0), own.a);
}
