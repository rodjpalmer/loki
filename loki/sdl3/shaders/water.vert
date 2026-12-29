#version 450
// loki/sdl3: water that moves (sdl:g3d, draw_water). The vertices are those of mesh.vert;
// u of a corner is how deep the water is there, in metres. The waves are also in
// std/water.loki (height_at) and in water.frag: keep the three in step.

layout(location = 0) in vec3 a_position;
layout(location = 1) in vec3 a_normal;
layout(location = 2) in vec2 a_uv;
layout(location = 3) in vec4 a_color;

layout(set = 1, binding = 0) uniform Water {
    mat4 view_projection;
    mat4 model;
    vec4 waves;            // x: height, y: length, z: time, w: depth everywhere (0: that of the corners)
    vec4 way;              // xy: where they go, z: speed
} w;

layout(location = 0) out vec3 v_world;
layout(location = 1) out float v_depth;
layout(location = 2) out vec4 v_color;

float wave(vec2 at) {
    float y = 0.0;
    float turn[4] = float[4](0.0, 0.61, -0.52, 1.13), size[4] = float[4](1.0, 0.62, 0.41, 0.27), high[4] = float[4](0.45, 0.28, 0.17, 0.10);
    for (int i = 0; i < 4; i++) {
        float c = cos(turn[i]), s = sin(turn[i]);
        vec2 d = vec2(w.way.x * c - w.way.y * s, w.way.x * s + w.way.y * c);
        float k = 6.2831853 / (w.waves.y * size[i]);
        y += high[i] * sin(k * dot(d, at) - sqrt(9.8 * k) * w.way.z * w.waves.z + float(i) * 1.7);
    }
    return y * w.waves.x;
}

void main() {
    vec4 world = w.model * vec4(a_position, 1.0);
    float depth = w.waves.w > 0.0 ? w.waves.w : a_uv.x;
    // no wave is higher than the water is deep
    world.y += wave(world.xz) * smoothstep(0.0, 1.0, depth / (w.waves.x * 2.0 + 0.0001));
    v_world = world.xyz;
    v_depth = depth;
    v_color = a_color;
    gl_Position = w.view_projection * world;
}
