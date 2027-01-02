#version 450
// loki/sdl3: the mesh shader for materials with a normal map, a glow map or
// reflections, and for all of them in a pass with shadows, a coat or wetness (sdl:g3d). Its light is that of mesh.frag, which draws all
// other materials: keep the two in step.
// SDL_GPU SPIR-V bindings: fragment samplers in set 2, uniforms in set 3.

layout(location = 0) in vec3 v_world;
layout(location = 1) in vec3 v_normal;
layout(location = 2) in vec2 v_uv;
layout(location = 3) in vec4 v_color;

layout(set = 2, binding = 0) uniform sampler2D u_texture;
layout(set = 2, binding = 1) uniform sampler2D u_normal;       // rgb: OpenGL's way up, a: shine
layout(set = 2, binding = 2) uniform sampler2D u_glow;
layout(set = 2, binding = 3) uniform sampler2D u_environment;  // the world all around, unrolled
layout(set = 2, binding = 4) uniform sampler2D u_mirror;       // the scene from below the surface
layout(set = 2, binding = 5) uniform sampler2D u_shadow;       // how far the sun sees
layout(set = 2, binding = 6) uniform sampler2D u_orm;          // occlusion, roughness, metallic
layout(set = 2, binding = 7) uniform sampler2D u_ao;           // optional independent AO
layout(set = 2, binding = 8) uniform sampler2D u_height;       // optional height map
layout(set = 2, binding = 9) uniform sampler2D u_emissive;     // optional emissive texture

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

layout(set = 3, binding = 1) uniform Material {
    vec4 color;
    vec4 params;           // x: unlit, y: specular strength, z: shininess, w: cut
} material;

layout(set = 3, binding = 2) uniform Surface {
    vec4 maps;             // x: bump, y: reflect, z: blur
    vec4 glow;             // rgb: multiplies the glow map, a: 1 if the colours of the mesh do too
    vec4 slide;            // xy: how far the normal and glow maps have moved, z: 1 if they do, w: from here it fades with the distance
    vec4 mirror;           // x: on, y: ripple, zw: 1 / size of the target
    vec4 sky;              // rgb: colour of the sky, a: strength of the environment (0: none)
    vec4 ground;           // rgb, a: rim, the soft light around the outline
    mat4 sun;              // from the world to the shadow map
    vec4 shadow;           // x: strength (0: none), y: how soft, z: a pixel of the map, w: a pixel in the world
    vec4 sun_scale;        // x: 1 / the square of what `sun` does to lengths across, y: along its light
    vec4 coat;             // rgb: what lies on everything, a: how much of it, 0..1 (0: none)
    vec4 coat_on;          // x: the steepest that holds it, as y of its normal, y: from this height, z: all of it so much higher, w: shine
    vec4 wet;              // x: how wet, y: how much of the flat ground is puddles, z: 1 / size of the coat's patches, w: so far away nothing is left of it (0: it doesn't fade)
    vec4 pbr;              // x: enabled, y: roughness, z: metallic, w: clearcoat
    vec4 height;           // x: scale, y: clearcoat roughness, z: IOR, w: height-map enabled
    vec4 emissive;         // x: emissive-map enabled
} surface;

layout(location = 0) out vec4 out_color;

// The normal of the map, turned to the surface. The directions in which the
// texture runs come from how the place and uv change between pixels, so meshes
// don't need tangents.
vec3 bumped(vec3 n, vec3 map) {
    vec3 dp1 = dFdx(v_world), dp2 = dFdy(v_world);
    vec2 duv1 = dFdx(v_uv), duv2 = dFdy(v_uv);
    vec3 p1 = cross(n, dp1), p2 = cross(dp2, n);
    float side = sign(dot(dp1, p2));
    vec3 t = (p2 * duv1.x + p1 * duv2.x) * side;
    vec3 b = (p2 * duv1.y + p1 * duv2.y) * side;
    float size = max(dot(t, t), dot(b, b));
    if (size <= 0.0) return n;
    float k = inversesqrt(size);
    return normalize(t * k * map.x - b * k * map.y + n * map.z);   // v runs down, y of the map up
}

vec3 surroundings(vec3 d, float blur) {
    // no picture: the sky above, the ground below, a soft horizon
    if (surface.sky.a <= 0.0) return mix(surface.ground.rgb, surface.sky.rgb, smoothstep(-0.25 - blur, 0.15 + blur, d.y));
    // as g3d.sphere has it; not quite to the poles, or up mixes with down
    vec2 uv = vec2(atan(d.z, d.x) / 6.2831853, clamp(acos(clamp(d.y, -1.0, 1.0)) / 3.1415927, 0.004, 0.996));
    return textureLod(u_environment, uv, blur * 7.0).rgb * surface.sky.a;
}

vec3 mirrored(vec2 shift, float blur) {
    vec2 uv = gl_FragCoord.xy * surface.mirror.zw;
    uv.x = 1.0 - uv.x;     // drawn the other way round, see begin_mirror
    uv += shift * surface.mirror.y;
    vec3 sum = texture(u_mirror, uv).rgb;
    if (blur <= 0.0) return sum;
    float total = 1.0;
    for (int i = 0; i < 12; i++) {
        float a = float(i) * 2.399963, r = sqrt((float(i) + 0.5) / 12.0) * blur * 0.05;
        sum += texture(u_mirror, uv + vec2(cos(a), sin(a) * 1.8) * r).rgb;
        total += 1.0;
    }
    return sum / total;
}

// How much of the sun gets here, 0..1. n is the normal of the mesh.
float sunlit(vec3 n) {
    float facing = dot(n, normalize(-scene.light_dir.xyz));
    vec3 p = (surface.sun * vec4(v_world + n * surface.shadow.w * 1.5, 1.0)).xyz;
    float edge = max(abs(p.x), abs(p.y));
    if (edge >= 1.0 || p.z >= 1.0 || p.z <= 0.0) return 1.0;
    vec2 uv = vec2(p.x, -p.y) * 0.5 + 0.5;

    // the surface goes on to all sides of this place: compare with it there
    vec3 slope = mat3(surface.sun) * n * surface.sun_scale.xxy;
    vec2 rise = abs(slope.z) > 0.0001 ? -slope.xy / slope.z : vec2(0.0);
    rise = clamp(vec2(rise.x, -rise.y) * 2.0, vec2(-8.0), vec2(8.0));

    float turn = fract(52.9829189 * fract(dot(gl_FragCoord.xy, vec2(0.06711056, 0.00583715)))) * 6.2831853;
    float size = 1.0 / surface.shadow.z;
    float open = 0.0;
    for (int i = 0; i < 12; i++) {
        float a = float(i) * 2.399963 + turn, r = sqrt((float(i) + 0.5) / 12.0) * surface.shadow.y;
        vec2 to = vec2(cos(a), sin(a)) * r;
        float z = p.z + dot(rise, to) - 0.00002;
        // four pixels, compared one by one and then mixed
        vec4 lit = step(vec4(z), textureGather(u_shadow, uv + to, 0));
        vec2 f = fract((uv + to) * size - 0.5);
        open += mix(mix(lit.w, lit.z, f.x), mix(lit.x, lit.y, f.x), f.y);
    }
    open = min(open / 12.0, smoothstep(0.0, 0.08, facing));      // sides away from the sun have no light to lose
    return mix(1.0, mix(open, 1.0, smoothstep(0.85, 1.0, edge)), surface.shadow.x);
}

float hash(vec3 p) {
    p = fract(p * 0.1031);
    p += dot(p, p.zyx + 31.32);
    return fract((p.x + p.y) * p.z);
}
float noise(vec3 p) {
    vec3 i = floor(p), f = fract(p);
    f = f * f * (3.0 - 2.0 * f);
    vec4 a = vec4(hash(i), hash(i + vec3(1, 0, 0)), hash(i + vec3(0, 1, 0)), hash(i + vec3(1, 1, 0)));
    vec4 b = vec4(hash(i + vec3(0, 0, 1)), hash(i + vec3(1, 0, 1)), hash(i + vec3(0, 1, 1)), hash(i + vec3(1, 1, 1)));
    vec4 c = mix(a, b, f.z);
    vec2 d = mix(c.xy, c.zw, f.y);
    return mix(d.x, d.y, f.x);
}
// How much of the coat lies here. n is the normal of the mesh.
float coated(vec3 n) {
    float holds = smoothstep(surface.coat_on.x - 0.12, surface.coat_on.x + 0.12, n.y);
    if (holds <= 0.0) return 0.0;
    vec3 p = v_world * surface.wet.z;
    float grain = noise(p) * 0.6 + noise(p * 3.7) * 0.28 + noise(p * 13.0) * 0.12;
    float amount = surface.coat.a;
    if (surface.coat_on.z > 0.0) amount *= smoothstep(0.0, 1.0, (v_world.y - surface.coat_on.y) / surface.coat_on.z);
    float level = clamp((n.y - surface.coat_on.x) / (1.0 - surface.coat_on.x), 0.0, 1.0);
    float from = 1.1 - 1.35 * amount;
    return holds * smoothstep(from - 0.1, from + 0.1, grain * 0.6 + level * 0.4) * smoothstep(0.0, 0.05, amount);
}

float distribution_ggx(vec3 n, vec3 h, float roughness) {
    float a = roughness * roughness;
    float a2 = a * a;
    float nh = max(dot(n, h), 0.0);
    float nh2 = nh * nh;
    float d = nh2 * (a2 - 1.0) + 1.0;
    return a2 / max(3.14159265 * d * d, 0.0001);
}

float geometry_schlick(float nv, float roughness) {
    float r = roughness + 1.0;
    float k = r * r / 8.0;
    return nv / max(nv * (1.0 - k) + k, 0.0001);
}

float geometry_smith(vec3 n, vec3 v, vec3 l, float roughness) {
    return geometry_schlick(max(dot(n, v), 0.0), roughness)
         * geometry_schlick(max(dot(n, l), 0.0), roughness);
}

vec3 fresnel_schlick(float cosine, vec3 f0) {
    return f0 + (1.0 - f0) * pow(1.0 - cosine, 5.0);
}

vec3 aces_film(vec3 x) {
    float a = 2.51;
    float b = 0.03;
    float c = 2.43;
    float d = 0.59;
    float e = 0.14;
    return clamp((x * (a * x + b)) / (x * (c * x + d) + e), 0.0, 1.0);
}

void main() {
    vec4 base = texture(u_texture, v_uv) * v_color * material.color;
    vec4 map = texture(u_normal, v_uv + surface.slide.xy);
    vec3 tilt = map.xyz * 2.0 - 1.0;
    if (surface.slide.z > 0.5) {
        // two that cross, as on water, or it would look like a moving carpet
        vec4 other = texture(u_normal, v_uv * 0.73 - surface.slide.yx * 0.8 + 0.37);
        tilt = tilt + (other.xyz * 2.0 - 1.0);
        map.a = (map.a + other.a) * 0.5;
    }
    vec3 glow = texture(u_glow, v_uv + surface.slide.xy).rgb * surface.glow.rgb * mix(vec3(1.0), v_color.rgb, surface.glow.a);
    tilt.xy *= surface.maps.x;
    vec3 n = normalize(v_normal);
    if (!gl_FrontFacing) n = -n;
    n = bumped(n, tilt);
    if (surface.wet.w > 0.0) base.a *= 1.0 - smoothstep(surface.slide.w, surface.wet.w, length(scene.camera_pos.xyz - v_world));
    if (base.a <= material.params.w) discard;          // here, as what's above needs the neighbours
    vec3 rgb = base.rgb;
    float shine = material.params.y, tight = material.params.z, reflects = surface.maps.y, mirror_blur = surface.maps.z;
    bool lit = material.params.x < 0.5;
    if (lit && surface.wet.x > 0.0) {
        vec3 flat_n = normalize(v_normal) * (gl_FrontFacing ? 1.0 : -1.0);
        float pool = noise(v_world * vec3(0.35, 0.0, 0.35)) * 0.7 + noise(v_world * vec3(1.3, 0.0, 1.3)) * 0.3;
        float puddle = surface.wet.y * smoothstep(0.96, 0.99, flat_n.y);
        puddle = puddle > 0.0 ? smoothstep(1.0 - puddle * 0.75, 1.06 - puddle * 0.75, pool) * min(surface.wet.x * 2.0, 1.0) : 0.0;
        float damp = surface.wet.x * smoothstep(-0.3, 0.4, flat_n.y);
        rgb *= 1.0 - 0.42 * max(damp, puddle);
        shine = max(shine, max(damp * 0.5, puddle));
        tight = mix(tight, 110.0, max(damp * 0.7, puddle));
        n = normalize(mix(n, flat_n, puddle));
        reflects = max(reflects, max(damp * 0.35, puddle * 0.85));
        mirror_blur = mix(mirror_blur, 0.35 * (1.0 - puddle), damp);
    }
    if (lit && surface.coat.a > 0.0) {
        vec3 flat_n = normalize(v_normal) * (gl_FrontFacing ? 1.0 : -1.0);
        float on = coated(flat_n);
        if (on > 0.0) {
            float grit = noise(v_world * 23.0) - 0.5;
            rgb = mix(rgb, surface.coat.rgb * (1.0 + grit * 0.12), on);
            // it lies soft over what is under it
            n = normalize(mix(n, normalize(flat_n + vec3(grit, 0.6, -grit) * 0.35), on * 0.85));
            shine = mix(shine, surface.coat_on.w, on);
            tight = mix(tight, 24.0, on);
            reflects *= 1.0 - on;
            glow *= 1.0 - on;
        }
    }
    vec3 to_eye = normalize(scene.camera_pos.xyz - v_world);

    if (lit) {
        if (surface.pbr.x > 0.5) {
            vec3 orm = surface.emissive.z > 0.5 ? texture(u_orm, v_uv).rgb
                                                : vec3(1.0, surface.pbr.y, surface.pbr.z);
            float ao = orm.r;
            vec4 separate_ao = texture(u_ao, v_uv);
            ao = min(ao, separate_ao.r);
            float roughness = clamp(orm.g, 0.04, 1.0);
            float metallic = clamp(orm.b, 0.0, 1.0);

            vec3 f0 = mix(vec3(surface.height.z > 0.0 ? pow((surface.height.z - 1.0) / (surface.height.z + 1.0), 2.0) : 0.04), rgb, metallic);
            vec3 diffuse_color = rgb * (1.0 - metallic);

            vec3 light = scene.ambient.rgb * ao;
            vec3 outgoing = vec3(0.0);
            vec3 l = normalize(-scene.light_dir.xyz);
            float nl = max(dot(n, l), 0.0);
            if (nl > 0.0) {
                vec3 sun = scene.light_color.rgb;
                if (surface.shadow.x > 0.0) {
                    vec3 flat_n = normalize(v_normal);
                    sun *= sunlit(gl_FrontFacing ? flat_n : -flat_n);
                }
                vec3 h = normalize(l + to_eye);
                float nv = max(dot(n, to_eye), 0.0);
                float nh = max(dot(n, h), 0.0);
                float vh = max(dot(to_eye, h), 0.0);
                float d = distribution_ggx(n, h, roughness);
                float g = geometry_smith(n, to_eye, l, roughness);
                vec3 f = fresnel_schlick(vh, f0);
                vec3 specular = d * g * f / max(4.0 * nv * nl, 0.0001);
                vec3 diffuse = diffuse_color * nl / 3.14159265;
                outgoing += sun * (diffuse + specular);
            }

            int count = int(scene.counts.x);
            for (int i = 0; i < 8; i++) {
                if (i >= count) break;
                vec3 d = scene.point_pos[i].xyz - v_world;
                float dist = length(d);
                float range = max(scene.point_pos[i].w, 0.0001);
                float fall = clamp(1.0 - dist / range, 0.0, 1.0);
                fall *= fall;
                vec3 pl = d / max(dist, 0.0001);
                float nl = max(dot(n, pl), 0.0);
                if (nl <= 0.0) continue;
                vec3 h = normalize(pl + to_eye);
                float nv = max(dot(n, to_eye), 0.0);
                float vh = max(dot(to_eye, h), 0.0);
                float dggx = distribution_ggx(n, h, roughness);
                float g = geometry_smith(n, to_eye, pl, roughness);
                vec3 f = fresnel_schlick(vh, f0);
                vec3 specular = dggx * g * f / max(4.0 * nv * nl, 0.0001);
                vec3 diffuse = diffuse_color * nl / 3.14159265;
                outgoing += scene.point_color[i].rgb * fall * (diffuse + specular);
            }

            vec3 environment = surroundings(reflect(-to_eye, n), roughness * 4.0);
            float nv = max(dot(n, to_eye), 0.0);
            vec3 fresnel = fresnel_schlick(nv, f0);
            vec3 ibl = environment * mix(diffuse_color, f0, metallic) * (1.0 - roughness * 0.55);
            light += ibl * ao;
            rgb = outgoing + light;

            if (surface.pbr.w > 0.0) {
                float cc_roughness = max(surface.height.y, 0.04);
                vec3 h = normalize(l + to_eye);
                float d = distribution_ggx(n, h, cc_roughness);
                float g = geometry_smith(n, to_eye, l, cc_roughness);
                float vh = max(dot(to_eye, h), 0.0);
                float nv = max(dot(n, to_eye), 0.0);
                float nl = max(dot(n, l), 0.0);
                float cc = d * g * 0.04 / max(4.0 * nv * nl, 0.0001);
                rgb += scene.light_color.rgb * cc * surface.pbr.w * nl;
            }
        } else {
            float shininess = max(tight, 1.0);
            float gleam = shine * map.a;

            vec3 l = normalize(-scene.light_dir.xyz);
            float diffuse = max(dot(n, l), 0.0);
            float spec = diffuse > 0.0 ? pow(max(dot(n, normalize(l + to_eye)), 0.0), shininess) : 0.0;
            vec3 sun = scene.light_color.rgb;
            if (surface.shadow.x > 0.0 && diffuse > 0.0) {
                vec3 flat_n = normalize(v_normal);
                sun *= sunlit(gl_FrontFacing ? flat_n : -flat_n);
            }
            vec3 light = scene.ambient.rgb + sun * diffuse;
            vec3 highlight = sun * spec * gleam;

            int count = int(scene.counts.x);
            for (int i = 0; i < 8; i++) {
                if (i >= count) break;
                vec3 d = scene.point_pos[i].xyz - v_world;
                float dist = length(d);
                float range = max(scene.point_pos[i].w, 0.0001);
                float fall = clamp(1.0 - dist / range, 0.0, 1.0);
                fall *= fall;
                vec3 pl = d / max(dist, 0.0001);
                float pd = max(dot(n, pl), 0.0);
                float ps = pd > 0.0 ? pow(max(dot(n, normalize(pl + to_eye)), 0.0), shininess) : 0.0;
                light += scene.point_color[i].rgb * pd * fall;
                highlight += scene.point_color[i].rgb * ps * fall * gleam;
            }
            if (surface.ground.a > 0.0) {
                float edge = pow(1.0 - clamp(dot(n, to_eye), 0.0, 1.0), 3.0);
                light += surface.ground.a * edge * (scene.ambient.rgb + sun * (0.3 + 0.9 * max(-dot(l, to_eye), 0.0)));
            }
            rgb = rgb * light + highlight;
        }
    }

    if (reflects > 0.0) {
        // more at a flat angle, as on water
        float straight = reflects * reflects;
        float edge = pow(1.0 - clamp(dot(n, to_eye), 0.0, 1.0), 5.0);
        float amount = (straight + (reflects - straight) * edge) * map.a;
        vec3 seen = surface.mirror.x > 0.5 ? mirrored(tilt.xy, mirror_blur)
                                           : surroundings(reflect(-to_eye, n), mirror_blur);
        rgb = mix(rgb, seen, amount);
        base.a = mix(base.a, 1.0, amount);           // a pane shows less of what's behind it
    }
    rgb += glow;
    if (surface.emissive.x > 0.5) {
        vec3 emitted = texture(u_emissive, v_uv).rgb;
        rgb += emitted * mix(vec3(1.0), v_color.rgb, surface.glow.a);
    }
    if (surface.pbr.x > 0.5) {
        rgb = aces_film(rgb);
        rgb = pow(rgb, vec3(1.0 / 2.2));
    }

    if (scene.fog_color.a > 0.5) {
        float dist = length(scene.camera_pos.xyz - v_world);
        float f = clamp((dist - scene.fog_range.x) / max(scene.fog_range.y - scene.fog_range.x, 0.0001), 0.0, 1.0);
        rgb = mix(rgb, scene.fog_color.rgb, f);
    }
    out_color = vec4(rgb, base.a);
}
