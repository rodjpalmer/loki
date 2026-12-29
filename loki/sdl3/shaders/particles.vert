#version 450
// loki/sdl3: dust, rain and sparks (sdl:effects). There are no vertices: each
// particle is six corners, and where it is follows from its number and the time.

layout(set = 1, binding = 0) uniform Particles {
    mat4 view_projection;
    vec4 eye;              // xyz, w: seed
    vec4 right;            // xyz of the camera, w: 1 for a burst
    vec4 up;               // xyz of the camera, w: swirl
    vec4 place;            // dust: where the eye is in the repeated box, 0..1; burst: where it started. w: time or age
    vec4 drift;            // dust: how far it has drifted, in boxes, 0..4
    vec4 box;              // dust: the size of the space it fills. w: size of a particle
    vec4 velocity;         // xyz, w: stretch, in seconds
    vec4 burst;            // x: spread, y: gravity, z: drag, w: life
    vec4 color;
    vec4 look;             // x: twinkle
} p;

layout(location = 0) out vec2 v_at;
layout(location = 1) out vec4 v_color;

float hash(uint n) {
    n ^= uint(p.eye.w);
    n = (n ^ 61u) ^ (n >> 16); n *= 9u; n ^= n >> 4; n *= 0x27d4eb2du; n ^= n >> 15;
    return float(n & 0xffffffu) / 16777216.0;
}

void main() {
    uint i = uint(gl_InstanceIndex) * 7u;
    vec3 r = vec3(hash(i), hash(i + 1u), hash(i + 2u));
    float r3 = hash(i + 3u), r4 = hash(i + 4u);
    vec2 corner = vec2[6](vec2(-1, -1), vec2(1, -1), vec2(1, 1), vec2(-1, -1), vec2(1, 1), vec2(-1, 1))[gl_VertexIndex];

    vec3 at, moves;
    float shown = 1.0;
    float size = p.box.w * (0.5 + r3);
    float time = p.place.w;
    if (p.right.w < 0.5) {
        // a box around the camera, which the particles go through and enter again
        // on its other side; they stay where they are when the camera moves
        vec3 sway = vec3(sin(time * (0.5 + r.x) + r.y * 40.0), sin(time * (0.4 + r.y) + r.z * 40.0) * 0.6, cos(time * (0.5 + r.z) + r.x * 40.0));
        float speed = 0.75 + 0.25 * floor(r4 * 4.0);       // quarters, so that drift can start again after 4 boxes
        vec3 in_box = fract(r + p.drift.xyz * speed - p.place.xyz);
        vec3 from_middle = abs(in_box - 0.5) * 2.0;
        shown = 1.0 - smoothstep(0.75, 1.0, max(from_middle.x, max(from_middle.y, from_middle.z)));
        at = p.eye.xyz + (in_box - 0.5) * p.box.xyz + sway * p.up.w;
        moves = p.velocity.xyz * speed;
        shown *= smoothstep(size * 2.0, size * 2.0 + 0.6, length(at - p.eye.xyz));      // none in your eye
    } else {
        float life = p.burst.w * (0.4 + 0.6 * r4);
        float age = time / max(life, 0.0001);
        if (time < 0.0 || age >= 1.0) { gl_Position = vec4(2.0, 2.0, 2.0, 1.0); v_at = vec2(0); v_color = vec4(0); return; }
        float a = r.x * 6.2831853, z = r.y * 2.0 - 1.0, s = sqrt(1.0 - z * z);
        vec3 start = p.velocity.xyz * (0.6 + 0.4 * r.z) + vec3(cos(a) * s, z, sin(a) * s) * p.burst.x * (0.3 + 0.7 * r3);
        float slow = exp(-p.burst.z * time);
        float gone = p.burst.z > 0.001 ? (1.0 - slow) / p.burst.z : time;
        at = p.place.xyz + start * gone - vec3(0, 0.5 * p.burst.y * time * time, 0);
        moves = start * slow - vec3(0, p.burst.y * time, 0);
        shown = 1.0 - age * age;
        size *= 1.0 - 0.6 * age;
    }
    shown *= 1.0 - p.look.x * (0.5 + 0.5 * sin(time * (3.0 + r4 * 5.0) + r3 * 60.0));

    vec3 x = p.right.xyz * size, y = p.up.xyz * size;
    vec3 trail = moves * p.velocity.w;
    if (dot(trail, trail) > size * size) {
        // drawn out along its way
        vec3 side = cross(normalize(trail), normalize(p.eye.xyz - at));
        float wide = length(side);
        if (wide > 0.0001) { x = side / wide * size; y = trail * 0.5; }
    }
    gl_Position = p.view_projection * vec4(at + x * corner.x + y * corner.y, 1.0);
    v_at = corner;
    v_color = vec4(p.color.rgb, p.color.a * shown);
}
