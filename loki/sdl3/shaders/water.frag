#version 450
// loki/sdl3: water (sdl:g3d, draw_water): clear where it is shallow, foam along the shore and
// on high waves, the sky or a mirror in it, and rings from what falls in. See water.vert.

layout(location = 0) in vec3 v_world;
layout(location = 1) in float v_depth;
layout(location = 2) in vec4 v_color;

layout(set = 2, binding = 0) uniform sampler2D u_environment;
layout(set = 2, binding = 1) uniform sampler2D u_mirror;
layout(set = 2, binding = 2) uniform sampler2D u_shadow;

layout(set = 3, binding = 0) uniform Scene {
    vec4 light_dir;
    vec4 light_color;
    vec4 ambient;
    vec4 camera_pos;
    vec4 fog_color;
    vec4 fog_range;
    vec4 point_pos[8];
    vec4 point_color[8];
    vec4 counts;
} scene;

layout(set = 3, binding = 1) uniform Water {
    vec4 waves;            // x: height, y: length, z: time
    vec4 way;              // xy: where they go, z: speed, w: ripples
    vec4 deep;             // rgb, w: metres that one can see down
    vec4 shallow;          // rgb, w: width of the foam, in metres of depth
    vec4 mirror;           // x: on, y: how much it reflects, zw: 1 / size of the target
    vec4 sky;              // rgb: colour of the sky, a: strength of the environment (0: none)
    vec4 ground;
    mat4 sun;
    vec4 shadow;           // x: strength (0: none), y: how soft
    vec4 rings[8];         // xy: place, z: since when, w: size (0: none)
} w;

layout(location = 0) out vec4 out_color;

float hash(vec2 p) {
    vec3 q = fract(vec3(p.xyx) * 0.1031);
    q += dot(q, q.yzx + 33.33);
    return fract((q.x + q.y) * q.z);
}
float noise(vec2 p) {
    vec2 i = floor(p), f = fract(p);
    f = f * f * (3.0 - 2.0 * f);
    return mix(mix(hash(i), hash(i + vec2(1, 0)), f.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), f.x), f.y);
}
// The threads between bubbles: 1 on them.
float foam_net(vec2 p, float time) {
    vec2 cell = floor(p), f = fract(p);
    float near = 9.0, next = 9.0;
    for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
        vec2 o = vec2(x, y);
        float h = hash(cell + o), g = hash(cell + o + 17.0);
        vec2 at = o + 0.5 + 0.38 * vec2(sin(time * (0.5 + h) + h * 40.0), cos(time * (0.5 + g) + g * 40.0)) - f;
        float d = dot(at, at);
        if (d < near) { next = near; near = d; } else if (d < next) next = d;
    }
    return 1.0 - smoothstep(0.02, 0.3, sqrt(next) - sqrt(near));
}

// x: height of the big waves, 0..1 of what they can be; yz: how steep the surface is, along x and z
vec3 surface(vec2 at, float calm, float pixel) {
    vec3 r = vec3(0.0);
    float turn[4] = float[4](0.0, 0.61, -0.52, 1.13), size[4] = float[4](1.0, 0.62, 0.41, 0.27), high[4] = float[4](0.45, 0.28, 0.17, 0.10);
    float time = w.waves.z;
    for (int i = 0; i < 4; i++) {
        float c = cos(turn[i]), s = sin(turn[i]);
        vec2 d = vec2(w.way.x * c - w.way.y * s, w.way.x * s + w.way.y * c);
        float length = w.waves.y * size[i], k = 6.2831853 / length;
        float phase = k * dot(d, at) - sqrt(9.8 * k) * w.way.z * time + float(i) * 1.7;
        r.x += high[i] * sin(phase);
        // waves smaller than a pixel would only flicker
        r.yz += d * high[i] * w.waves.x * k * cos(phase) * calm * (1.0 - smoothstep(0.15, 0.5, pixel / length));
    }
    if (w.way.w > 0.0) {
        // ripples: many directions, on water that is itself pushed about, so that no pattern shows
        vec2 p = at + 0.5 * vec2(noise(at * 0.6 + time * 0.1), noise(at * 0.6 + 31.0 - time * 0.1));
        for (int i = 0; i < 6; i++) {
            float a = float(i) * 2.399963 + 0.4, length = 1.3 * pow(0.74, float(i)), k = 6.2831853 / length;
            vec2 d = vec2(cos(a), sin(a));
            r.yz += d * cos(k * dot(d, p) - sqrt(9.8 * k) * time * 0.6 + float(i)) * 0.09 * w.way.w * (1.0 - smoothstep(0.15, 0.5, pixel / length));
        }
    }
    for (int i = 0; i < 8; i++) {
        float force = w.rings[i].w, age = time - w.rings[i].z;
        if (force <= 0.0 || age < 0.0 || age > 5.0) continue;
        vec2 d = at - w.rings[i].xy;
        float far = length(d), wide = 0.28 + 0.12 * force, x = (far - age * 1.5) / wide;
        if (far > 0.001 && abs(x) < 8.0)
            r.yz += d / far * cos(x * 3.0) * exp(-x * x * 0.12) * exp(-age * 0.9) * min(force, 2.0) * 0.5 * smoothstep(0.0, 0.3, far) * (1.0 - smoothstep(0.2, 0.6, pixel));
    }
    return r;
}

vec3 surroundings(vec3 d) {
    if (w.sky.a <= 0.0) return mix(w.ground.rgb, w.sky.rgb, smoothstep(-0.25, 0.15, d.y));
    vec2 uv = vec2(atan(d.z, d.x) / 6.2831853, clamp(acos(clamp(d.y, -1.0, 1.0)) / 3.1415927, 0.004, 0.996));
    return textureLod(u_environment, uv, 1.0).rgb * w.sky.a;
}

float sunlit() {
    vec3 p = (w.sun * vec4(v_world, 1.0)).xyz;
    float edge = max(abs(p.x), abs(p.y));
    if (edge >= 1.0 || p.z >= 1.0 || p.z <= 0.0) return 1.0;
    vec2 uv = vec2(p.x, -p.y) * 0.5 + 0.5;
    float open = 0.0;
    for (int i = 0; i < 8; i++) {
        float a = float(i) * 2.399963, r = sqrt((float(i) + 0.5) / 8.0) * w.shadow.y;
        open += step(p.z - 0.0005, textureLod(u_shadow, uv + vec2(cos(a), sin(a)) * r, 0.0).r) / 8.0;
    }
    return mix(1.0, mix(open, 1.0, smoothstep(0.85, 1.0, edge)), w.shadow.x);
}

void main() {
    float pixel = max(length(dFdx(v_world.xz)), length(dFdy(v_world.xz)));
    float calm = smoothstep(0.0, 1.0, v_depth / (w.waves.x * 2.0 + 0.0001));
    vec3 s = surface(v_world.xz, calm, pixel);
    float depth = v_depth + s.x * w.waves.x * calm;
    if (depth <= 0.0) discard;

    vec3 n = normalize(vec3(-s.y, 1.0, -s.z));
    vec3 to_eye = normalize(scene.camera_pos.xyz - v_world);
    bool below = to_eye.y < 0.0;
    if (below) n = -n;
    vec3 l = normalize(-scene.light_dir.xyz);
    vec3 sun = scene.light_color.rgb * (w.shadow.x > 0.0 ? sunlit() : 1.0);

    vec3 light = scene.ambient.rgb + sun * (0.35 + 0.65 * max(dot(vec3(0.0, 1.0, 0.0), l), 0.0));
    vec3 lamps = vec3(0.0);
    for (int i = 0; i < 8; i++) {
        if (i >= int(scene.counts.x)) break;
        vec3 d = scene.point_pos[i].xyz - v_world;
        float dist = length(d), fall = clamp(1.0 - dist / max(scene.point_pos[i].w, 0.0001), 0.0, 1.0);
        vec3 pl = d / max(dist, 0.0001);
        light += scene.point_color[i].rgb * fall * fall * max(pl.y, 0.0) * 0.5;
        lamps += scene.point_color[i].rgb * fall * fall * pow(max(dot(n, normalize(pl + to_eye)), 0.0), 120.0);
    }

    // one looks through more water at a flat angle
    float through = depth * mix(1.0, 1.0 / max(abs(to_eye.y), 0.25), 0.5);
    float murky = 1.0 - exp(-3.0 * through / max(w.deep.w, 0.01));
    vec3 body = mix(w.shallow.rgb, w.deep.rgb, murky) * v_color.rgb;
    // light comes through the tops of the waves
    body += w.shallow.rgb * max(s.x, 0.0) * min(w.waves.x, 1.0) * 0.35 * calm;
    vec3 rgb = body * light;
    float a = mix(0.12, 1.0, murky) * v_color.a;

    float facing = clamp(dot(n, to_eye), 0.0, 1.0);
    float bright = below ? 0.0 : (0.02 + 0.98 * pow(1.0 - facing, 5.0)) * w.mirror.y;
    if (bright > 0.0) {
        vec3 seen;
        if (w.mirror.x > 0.5) {
            vec2 uv = gl_FragCoord.xy * w.mirror.zw;
            uv.x = 1.0 - uv.x;
            // less shaken far away, where a pixel sees many waves
            seen = texture(u_mirror, uv + vec2(s.y, -s.z) * 0.12 / (1.0 + 0.02 * length(scene.camera_pos.xyz - v_world))).rgb;
        } else {
            vec3 r = reflect(-to_eye, n);
            r.y = abs(r.y);
            seen = surroundings(r);
        }
        rgb = mix(rgb, seen, bright);
        a = mix(a, 1.0, bright);
    }
    vec3 glint = below ? vec3(0.0) : sun * pow(max(dot(n, normalize(l + to_eye)), 0.0), 260.0) * 1.6 * w.mirror.y + lamps;
    rgb += glint;
    a = clamp(a + max(glint.r, max(glint.g, glint.b)), 0.0, 1.0);

    if (w.shallow.w > 0.0 && !below) {
        float time = w.waves.z;
        float coarse = smoothstep(0.1, 0.7, pixel);
        float net = foam_net(v_world.xz * 1.7 + 0.4 * noise(v_world.xz * 0.8 + time * 0.2), time);
        net = mix(max(net, 0.6 * foam_net(v_world.xz * 4.3, time * 1.4)), 0.45, coarse);
        // lines that come in and run out on the shore
        float shore = 1.0 - clamp(depth / w.shallow.w, 0.0, 1.0);
        float lap = 0.5 + 0.5 * sin(depth / w.shallow.w * 9.0 + time * 1.1 + 4.0 * noise(v_world.xz * 0.25));
        float white = shore * shore * (0.35 + 0.65 * lap) * (0.35 + net) + smoothstep(0.86, 1.0, shore) * 0.7;
        // and the tops of waves that are high for their length
        float steep = clamp(w.waves.x / w.waves.y * 14.0 - 0.45, 0.0, 1.0);
        white += smoothstep(0.35, 0.95, s.x + 0.5 * (noise(v_world.xz * 0.5 + time * 0.3) - 0.5)) * net * steep * calm;
        white = clamp(white, 0.0, 0.95);
        rgb = mix(rgb, vec3(0.93, 0.96, 0.97) * light, white);
        a = mix(a, 1.0, white);
    }
    a *= smoothstep(0.0, 0.04, depth);     // no hard edge on the sand

    if (scene.fog_color.a > 0.5) {
        float dist = length(scene.camera_pos.xyz - v_world);
        float f = clamp((dist - scene.fog_range.x) / max(scene.fog_range.y - scene.fog_range.x, 0.0001), 0.0, 1.0);
        rgb = mix(rgb, scene.fog_color.rgb, f);
        a = mix(a, 1.0, f);
    }
    out_color = vec4(rgb, a);
}
