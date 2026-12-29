#version 450
// loki/sdl3 built-in mesh shader (sdl:g3d): Blinn-Phong with one directional
// light, ambient light, up to 8 point lights and linear fog.
// SDL_GPU SPIR-V bindings: fragment samplers in set 2, uniforms in set 3.

layout(location = 0) in vec3 v_world;
layout(location = 1) in vec3 v_normal;
layout(location = 2) in vec2 v_uv;
layout(location = 3) in vec4 v_color;

layout(set = 2, binding = 0) uniform sampler2D u_texture;

layout(set = 3, binding = 0) uniform Scene {
    vec4 light_dir;        // xyz: direction the light travels
    vec4 light_color;      // rgb * intensity
    vec4 ambient;          // rgb * intensity
    vec4 camera_pos;       // xyz
    vec4 fog_color;        // rgb, a: 1 when fog is on
    vec4 fog_range;        // x: start, y: end
    vec4 point_pos[8];     // xyz, w: range
    vec4 point_color[8];   // rgb * intensity
    vec4 counts;           // x: point lights in use
} scene;

layout(set = 3, binding = 1) uniform Material {
    vec4 color;            // rgba 0..1
    vec4 params;           // x: unlit, y: specular strength, z: shininess, w: cut
} material;

layout(location = 0) out vec4 out_color;

void main() {
    vec4 base = texture(u_texture, v_uv) * v_color * material.color;
    if (base.a <= material.params.w) discard;
    vec3 rgb = base.rgb;

    if (material.params.x < 0.5) {
        vec3 n = normalize(v_normal);
        if (!gl_FrontFacing) n = -n;     // two-sided lighting for planes seen from behind
        vec3 to_eye = normalize(scene.camera_pos.xyz - v_world);
        float shininess = max(material.params.z, 1.0);

        vec3 l = normalize(-scene.light_dir.xyz);
        float diffuse = max(dot(n, l), 0.0);
        float spec = diffuse > 0.0 ? pow(max(dot(n, normalize(l + to_eye)), 0.0), shininess) : 0.0;
        vec3 light = scene.ambient.rgb + scene.light_color.rgb * diffuse;
        vec3 highlight = scene.light_color.rgb * spec * material.params.y;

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
            highlight += scene.point_color[i].rgb * ps * fall * material.params.y;
        }
        rgb = rgb * light + highlight;
    }

    if (scene.fog_color.a > 0.5) {
        float dist = length(scene.camera_pos.xyz - v_world);
        float f = clamp((dist - scene.fog_range.x) / max(scene.fog_range.y - scene.fog_range.x, 0.0001), 0.0, 1.0);
        rgb = mix(rgb, scene.fog_color.rgb, f);
    }
    out_color = vec4(rgb, base.a);
}
