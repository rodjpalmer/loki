#version 450
// loki/sdl3: a sky that is worked out for every pixel (sdl:g3d, Sky): sun, moon, stars and clouds.
// Either what the camera sees of it (draw_sky), or all around as a picture (paint_sky).
layout(location = 0) in vec2 v_uv;
layout(set = 3, binding = 0) uniform Heavens {
    mat4 to_world;         // from the screen to a direction
    vec4 mode;             // x: 1 all around, y: time
    vec4 zenith;           // rgb, w: how fast it gets there from the horizon
    vec4 horizon;          // rgb
    vec4 ground;           // rgb
    vec4 sun_at;           // xyz: where it is, w: its radius (0: none)
    vec4 sun;              // rgb, w: stripes
    vec4 glow;             // rgb: the light around it, w: how much
    vec4 moon_at;          // xyz, w: radius (0: none)
    vec4 moon;             // rgb, w: phase, 0 new .. 0.5 full .. 1
    vec4 stars;            // x: how bright, y: of the nebula, zw: where the clouds have drifted to
    vec4 nebula;           // rgb
    vec4 cloud;            // rgb where the sun is on them, w: how much of the sky
    vec4 shade;            // rgb of their undersides, w: size
    vec4 flash;            // xyz: where lightning is, w: how bright
} sky;
layout(location = 0) out vec4 out_color;

float hash(vec3 p) {
    p = fract(p * 0.1031);
    p += dot(p, p.zyx + 31.32);
    return fract((p.x + p.y) * p.z);
}
float noise(vec3 p) {
    vec3 i = floor(p), f = fract(p);
    f = f * f * (3.0 - 2.0 * f);
    return mix(mix(mix(hash(i), hash(i + vec3(1, 0, 0)), f.x), mix(hash(i + vec3(0, 1, 0)), hash(i + vec3(1, 1, 0)), f.x), f.y),
               mix(mix(hash(i + vec3(0, 0, 1)), hash(i + vec3(1, 0, 1)), f.x), mix(hash(i + vec3(0, 1, 1)), hash(i + vec3(1, 1, 1)), f.x), f.y), f.z);
}
float layers(vec3 p, int n) {
    float sum = 0.0, high = 0.5, all = 0.0;
    for (int i = 0; i < n; i++) {
        sum += noise(p) * high;
        all += high;
        high *= 0.5;
        p = vec3(p.x * 0.8 - p.z * 0.6, p.y, p.x * 0.6 + p.z * 0.8) * 2.03 + 17.1;
    }
    return sum / all;
}

// Points of light in cells of a grid through which the direction goes
float stars(vec3 d, float cells, float share, float time) {
    vec3 p = d * cells, cell = floor(p);
    float h = hash(cell);
    if (h > share) return 0.0;
    vec3 at = cell + 0.5 + 0.3 * (vec3(hash(cell + 3.1), hash(cell + 7.7), hash(cell + 11.3)) * 2.0 - 1.0);
    float away = length(cross(normalize(at), d)) * cells;
    float bright = 0.35 + 0.65 * hash(cell + 23.0);
    return smoothstep(0.16, 0.0, away) * bright * bright * (0.8 + 0.2 * sin(time * (1.0 + 4.0 * hash(cell + 5.0)) + h * 900.0));
}

void main() {
    vec3 d;
    if (sky.mode.x > 0.5) {
        float round = v_uv.x * 6.2831853, down = v_uv.y * 3.1415927;
        d = vec3(cos(round) * sin(down), cos(down), sin(round) * sin(down));
    } else {
        vec4 far = sky.to_world * vec4(v_uv.x * 2.0 - 1.0, 1.0 - v_uv.y * 2.0, 1.0, 1.0);
        d = normalize(far.xyz / far.w);
    }
    float time = sky.mode.y, up = max(d.y, 0.0);
    vec3 rgb = mix(sky.horizon.rgb, sky.zenith.rgb, 1.0 - pow(1.0 - up, sky.zenith.w));
    float open = 1.0;      // how much is seen of what lies behind the clouds

    // clouds, on a flat layer high up: towards the horizon they crowd together
    vec4 clouds = vec4(0.0);
    if (sky.cloud.w > 0.0 && d.y > 0.0) {
        vec2 at = d.xz / (d.y + 0.16) * 2.4 / sky.shade.w;
        vec3 p = vec3(at.x - sky.stars.z, time * 0.012, at.y - sky.stars.w);
        float n = layers(p, 6), low = mix(0.76, 0.12, sky.cloud.w);
        float thick = smoothstep(low, low + mix(0.2, 0.34, sky.cloud.w), n);
        // thinner towards the sun means that it shines in from there
        vec2 to_sun = sky.sun_at.xz / max(length(sky.sun_at.xyz), 0.001);
        float lit = clamp(0.62 + (n - layers(p + vec3(to_sun.x, 0.0, to_sun.y) * 0.35, 4)) * 3.0 - thick * 0.25, 0.0, 1.0);
        vec3 c = mix(sky.shade.rgb, sky.cloud.rgb, lit);
        float near_sun = max(dot(d, sky.sun_at.xyz), 0.0);
        c += sky.glow.rgb * sky.glow.w * pow(near_sun, 12.0) * 0.45 * (1.0 - thick * 0.6);
        c += vec3(0.80, 0.84, 1.0) * sky.flash.w * (0.25 + 1.6 * pow(max(dot(d, sky.flash.xyz), 0.0), 10.0)) * (0.4 + 0.6 * n);
        clouds = vec4(c, thick * smoothstep(0.0, 0.13, d.y));
        open = 1.0 - clouds.a;
    }

    float clear_air = smoothstep(0.0, 0.25, d.y) * open;
    if (sky.stars.y > 0.0 && d.y > 0.0) {
        float n = layers(d * 2.6 + 4.0, 5), m = layers(d * 5.0 - 9.0, 4);
        rgb += sky.nebula.rgb * sky.stars.y * smoothstep(0.42, 0.8, n) * (0.35 + m) * clear_air;
    }
    float moon_hides = 0.0;
    vec3 moon = vec3(0.0);
    if (sky.moon_at.w > 0.0 && dot(d, sky.moon_at.xyz) > 0.0) {
        vec3 side = normalize(cross(vec3(0.0, 1.0, 0.001), sky.moon_at.xyz)), top = cross(sky.moon_at.xyz, side);
        vec2 q = vec2(dot(d, side), dot(d, top)) / sky.moon_at.w;
        float r = length(q);
        moon_hides = smoothstep(1.02, 0.96, r);
        if (moon_hides > 0.0) {
            vec3 n = vec3(q, sqrt(max(1.0 - r * r, 0.0)));
            float turn = sky.moon.w * 6.2831853;
            float day = smoothstep(-0.06, 0.12, dot(n, vec3(sin(turn), 0.0, -cos(turn))));
            float seas = 0.72 + 0.28 * smoothstep(0.35, 0.6, layers(n * 2.3 + 5.0, 4));
            moon = sky.moon.rgb * seas * (0.03 + 0.97 * day) * moon_hides;
        }
        float full = 0.5 - 0.5 * cos(sky.moon.w * 6.2831853);
        moon += sky.moon.rgb * 0.16 * full * exp(-max(r - 1.0, 0.0) * 0.45);
    }
    if (sky.stars.x > 0.0 && d.y > 0.0) {
        float s = stars(d, 60.0, 0.05, time) * 1.2 + stars(d, 130.0, 0.07, time) * 0.7;
        rgb += vec3(0.86, 0.92, 1.0) * s * sky.stars.x * clear_air * (1.0 - moon_hides);
    }
    rgb += moon * smoothstep(-0.02, 0.06, d.y) * open;

    // the sun, and the air that it lights up around it, most of all when it is low
    if (sky.glow.w > 0.0) {
        float c = max(dot(d, sky.sun_at.xyz), 0.0);
        float low = 1.0 - smoothstep(0.0, 0.5, abs(sky.sun_at.y));
        float band = exp(-abs(d.y) * 5.0) * pow(c, 3.0) * low;
        vec3 more = sky.glow.rgb * sky.glow.w * (pow(c, 180.0) * 0.4 + pow(c, 14.0) * 0.16 + band * 0.4) * mix(open, 1.0, 0.25) * smoothstep(-0.3, 0.02, d.y);
        rgb += min(more, 1.0) * max(1.0 - rgb, 0.0);       // never past white, which would take its colour away
    }
    if (sky.sun_at.w > 0.0 && dot(d, sky.sun_at.xyz) > 0.0) {
        vec3 side = normalize(cross(vec3(0.0, 1.0, 0.001), sky.sun_at.xyz)), top = cross(sky.sun_at.xyz, side);
        vec2 q = vec2(dot(d, side), dot(d, top)) / sky.sun_at.w;
        float disc = smoothstep(1.03, 0.97, length(q));
        if (sky.sun.w > 0.0) {
            // bars that get wider towards its lower edge, as on the covers of the eighties
            float down = 0.35 - (d.y - sky.sun_at.y) / sky.sun_at.w;
            if (down > 0.0) disc *= mix(1.0, smoothstep(0.0, 0.08, abs(fract(down * 5.0) - 0.5) - down * 0.30), sky.sun.w);
            rgb = mix(rgb, mix(sky.sun.rgb, sky.glow.rgb, smoothstep(0.7, -0.9, q.y)), disc * open * smoothstep(-0.01, 0.005, d.y));
        } else rgb = mix(rgb, sky.sun.rgb * 1.25, disc * open * smoothstep(-0.01, 0.005, d.y));
    }

    rgb = mix(rgb, clouds.rgb, clouds.a);
    rgb += vec3(0.55, 0.60, 0.80) * sky.flash.w * 0.35 * up;
    // land that is further than the fog has the colour of the horizon
    if (d.y < 0.0) rgb = mix(sky.horizon.rgb, sky.ground.rgb, smoothstep(0.12, 0.7, -d.y)) + (rgb - sky.horizon.rgb) * smoothstep(-0.06, 0.0, d.y);
    // too little for the eye to see, but without it there are bands of colour
    rgb += (hash(vec3(gl_FragCoord.xy, 1.0)) - 0.5) / 255.0;
    out_color = vec4(max(rgb, 0.0), 1.0);
}
