#version 450
// loki/sdl3: many copies of a mesh in one draw (sdl:g3d, draw_copies). The vertices are
// those of mesh.vert; each copy has a place of its own. They can bend in the wind and
// away from whoever walks through them, and shrink away with the distance.

layout(location = 0) in vec3 a_position;
layout(location = 1) in vec3 a_normal;
layout(location = 2) in vec2 a_uv;
layout(location = 3) in vec4 a_color;
layout(location = 4) in vec4 a_place;      // xyz, w: turned around y, in radians
layout(location = 5) in vec4 a_look;       // x: size, yzw: colour

layout(set = 1, binding = 0) uniform Copies {
    mat4 view_projection;
    vec4 eye;              // xyz, w: how far they are seen (0: anywhere)
    vec4 wind;             // xz: direction, y: strength, w: time
    vec4 look;             // x: sway, y: 1 / height of the mesh
    vec4 press[8];         // xyz, w: radius (0: none)
} c;

layout(location = 0) out vec3 v_world;
layout(location = 1) out vec3 v_normal;
layout(location = 2) out vec2 v_uv;
layout(location = 3) out vec4 v_color;

void main() {
    vec3 root = a_place.xyz;
    float own = fract(sin(dot(root.xz, vec2(12.9898, 78.233))) * 43758.5453);
    float size = a_look.x;
    if (c.eye.w > 0.0) {
        // one after the other from two thirds of the way, or the edge would show
        float last = c.eye.w * (0.65 + 0.35 * own);
        size *= clamp((last - distance(root, c.eye.xyz)) / (c.eye.w * 0.12), 0.0, 1.0);
    }
    float s = sin(a_place.w), co = cos(a_place.w);
    mat3 turn = mat3(co, 0.0, -s,  0.0, 1.0, 0.0,  s, 0.0, co);
    vec3 p = turn * a_position * size;
    float t = clamp(a_position.y * c.look.y, 0.0, 1.0);     // 0 at the root, 1 at the top

    if (c.look.x > 0.0 && p.y > 0.0) {
        vec2 dir = c.wind.xz, across = vec2(-dir.y, dir.x);
        float time = c.wind.w;
        // gusts that run over the land, and a flutter of its own
        float along = dot(root.xz, dir), aside = dot(root.xz, across);
        float gust = 0.5 + 0.5 * sin(along * 0.16 - time * 1.7 + 1.6 * sin(aside * 0.09 + time * 0.23));
        float ripple = sin(along * 0.9 - time * 3.9 + own * 3.0);
        float flutter = sin(time * (5.0 + own * 3.0) + own * 40.0 + t * 2.0);
        vec2 bend = dir * (0.25 + 0.75 * gust + 0.16 * ripple) + (across * 0.7 + dir * 0.3) * flutter * 0.13;
        bend *= c.wind.y * c.look.x * t * t;

        float low = 0.0;
        for (int i = 0; i < 8; i++) {
            vec4 by = c.press[i];
            if (by.w <= 0.0 || abs(by.y - root.y) > by.w + 1.0) continue;
            vec2 d = root.xz + p.xz - by.xz;
            float far = length(d);
            float k = 1.0 - smoothstep(0.35, 1.0, far / by.w);
            bend += (far > 0.001 ? d / far : dir) * k * t * 0.9;
            low = max(low, k);
        }
        // as long as before, so what goes sideways also comes down
        float side = length(bend);
        if (side > 0.95) { bend *= 0.95 / side; side = 0.95; }
        p.xz += bend * p.y;
        p.y *= sqrt(1.0 - side * side) * (1.0 - 0.5 * low);
    }
    vec3 world = root + p;
    v_world = world;
    v_normal = turn * a_normal;
    v_uv = a_uv;
    v_color = a_color * vec4(a_look.yzw, 1.0);
    // nothing is left of it: out of the picture
    gl_Position = size > 0.0 ? c.view_projection * vec4(world, 1.0) : vec4(2.0, 2.0, 2.0, 1.0);
}
