// sdl:g3d - 3D scenes on top of sdl:gpu: meshes, a camera, lights and
// materials, drawn with the built-in shaders in shaders/ (embedded here).
package loki_sdl3

import "base:runtime"
import "core:math"
import "core:math/linalg"
import "core:reflect"
import "core:slice"
import "core:strconv"
import "core:strings"
import loki ".."
import SDL "vendor:sdl3"

G3D_MODULE :: `
// sdl:g3d - 3D without writing shaders. Needs window_open_3d().
//
//     import "sdl:gpu";
//     import "sdl:g3d";
//     gpu.Target view = gpu.window_target(4);
//     g3d.Mesh box = g3d.cube(1);
//     g3d.Camera cam = g3d.Camera{.x = 3, .y = 2, .z = 5};          // looks at 0,0,0
//
//     g3d.begin(view, cam, 20, 24, 32);                              // sky colour
//     g3d.draw(box, g3d.Transform{.y = 0.5, .yaw = t * 45}, g3d.material(220, 120, 60));
//     g3d.grid(10, 10, 80, 80, 90);
//     g3d.end();
//     draw_texture(view.texture, 0, 0, window_width(), window_height());
//     draw_text("HUD on top", 10, 10);                               // 2D as usual
//     present();
//
// Right-handed, y up, units are yours (metres work well). Angles in degrees.
// Struct fields left at 0 mean the defaults below, so Camera{} and
// Transform{} work as they are.

import "gpu";

class Camera {
    float x, y, z;          // where it is
    float tx, ty, tz;       // what it looks at
    float fov;              // vertical field of view in degrees (0: 60)
    float near, far;        // clip distances (0: 0.1 and 1000)
    bool ortho;             // orthographic instead of perspective
    float size;             // ortho: the height it sees (0: 10)
    float roll;             // tilts it, in degrees, the way Transform's roll does
}

class Transform {
    float x, y, z;
    float yaw, pitch, roll; // degrees: around y, then x, then z
    float scale;            // 0: 1
    float sx, sy, sz;       // per-axis scale (0: use scale)
}

class Material {
    int r, g, b, a;         // a: 0 means opaque; below 255 blends (draw those last, far to near)
    Texture texture;        // optional: from load_texture(), or a gpu.Target's .texture
    bool smooth;            // filter the texture (false: crisp pixels)
    bool unlit;             // ignore lights: flat colour
    float specular;         // highlight strength, 0..1
    float shininess;        // highlight size: 8 broad .. 128 tight (0: 32)
    bool wireframe;

    // Modern physically based rendering is opt-in. Legacy and old-school materials keep
    // all existing fields and shader behaviour.
    bool pbr;               // use the GGX/direct-light PBR surface path
    float roughness;        // 0 mirror .. 1 diffuse (factor; 0: 0.5)
    float metallic;         // 0 dielectric .. 1 metal
    float ior;              // dielectric F0 index of refraction (0: 1.5)
    float clearcoat;        // clearcoat strength, 0..1
    float clearcoat_roughness; // clearcoat highlight roughness
    Texture orm_map;        // glTF-compatible RGB: AO, roughness, metallic
    Texture ao_map;         // optional independent occlusion
    Texture height_map;     // optional height/relief map
    float height_scale;     // optional height map strength
    Texture emissive_map;   // optional emissive texture

    // Effects, all off when left at 0. Only materials that use them pay for them.
    Texture normal_map;     // bumps: the light falls on the picture as if it had this shape
    float bump;             // how strong they are (0: 1)
    Texture glow_map;       // what shines by itself, also in the dark
    float glow;             // how bright (0: 1 with a glow_map). Without a map all of the material shines
    float reflect;          // how much it reflects of what's around, 0..1: see environment()
    float blur;             // of the reflections, 0..1
    Texture mirror;         // reflects this instead, on flat ground: a target of begin_mirror()
    float slide_u, slide_v; // moves the normal and glow maps over it, 1 being the whole picture: water, lava

    float cut;              // leaves out what has this alpha or less, 0..1. About 0.5 for leaves and
                            // fences whose texture has mipmaps, which would grow solid far away
    bool blend;             // what its texture has between clear and solid is see-through: smoke, glows, glass.
                            // Drawn like an a below 255: after the solid things, see sort()
    float bare;             // how much less of coat() and wet() it gets, 0..1. 1: none, for what moves or is indoors
    float fade_from, fade_to; // dissolves with the distance to the camera, between these (0: it doesn't). With an a
                            // below 255: detail that lies over something plainer
    float rim;              // light in the fine hairs of its outline, most against the sun: fur, moss, cloth. 0..1
}

// Water, for draw_water. std:3d/water has lakes and seas ready made, and surfaces that know how deep they are.
class Water {
    int deep, shallow;      // colours, 0xRRGGBB
    float clear;            // metres one can see down (0: 3)
    float depth;            // how deep it is everywhere. 0: the mesh knows, u of its corners being metres
    float waves, length;    // how high they go over the level, and from one to the next (0: 8), in metres
    float to_x, to_z;       // where they go (0, 0: to +x)
    float speed;            // 0: 1, as real ones
    float ripples;          // small ones on top, about 0..1
    float foam;             // along the shore: down to this depth, in metres
    float reflect;          // the sky, environment() or mirror, 0..1
    Texture mirror;         // of begin_mirror() at its level, for calm water
}

// What lies on everything that looks up: snow, sand, moss, ash.
class Coat {
    int r, g, b;
    float amount;           // 0..1
    float steep;            // the steepest it lies on: 0 only flat ground .. 1 walls (0: 0.6)
    float from, over;       // it starts at this height, and all of it is there so many metres higher (0: at any height)
    float size;             // of the patches it comes in, in metres (0: 1.5)
    float shine;
}
Coat snow(float amount) { return Coat{.r = 206, .g = 216, .b = 232, .amount = amount, .steep = 0.65, .shine = 0.35}; }
Coat sand(float amount) { return Coat{.r = 214, .g = 184, .b = 132, .amount = amount, .steep = 0.4, .size = 2.5, .shine = 0.05}; }
Coat moss(float amount) { return Coat{.r = 86, .g = 118, .b = 48, .amount = amount, .steep = 0.7, .size = 0.7, .shine = 0.02}; }
Coat ash(float amount)  { return Coat{.r = 74, .g = 70, .b = 70, .amount = amount, .steep = 0.5, .shine = 0.02}; }

// A sky worked out for every pixel, for draw_sky and paint_sky. std:3d/sky makes one for each hour and weather.
class Sky {
    int zenith, horizon, ground;    // colours, 0xRRGGBB. Give fog() the colour of the horizon
    float haze;                     // how far up the horizon's colour goes: 0 to 1 (0: 0.5)
    int sun, glow;                  // of its disc, and of the air around it
    float sun_dx, sun_dy, sun_dz;   // the direction it shines, as for sun()
    float sun_size, sun_glow;       // radius in degrees (0: no disc), and how bright the air is around it
    float stripes;                  // bars across a big sun, 0..1
    int moon;
    float moon_dx, moon_dy, moon_dz;    // the direction it shines
    float moon_size, moon_phase;    // radius in degrees (0: none); 0 new, 0.5 full, 1 new again
    float stars;                    // 0..1
    float nebula;                   // 0..1, in this colour:
    int nebula_color;
    float clouds;                   // how much of the sky, 0..1
    float cloud_size;               // 0: 1
    int cloud, cloud_shade;         // where the sun is on them, and from below
    float cloud_x, cloud_z;         // where they have drifted to: add the wind to it
    float flash;                    // lightning behind the clouds, 0..1, in this direction:
    float flash_x, flash_y, flash_z;
}

class Mesh { int id; int vertices; int triangles; }
class Copies { int id; int count; }

// A picture that turns to whoever looks at it, for billboard(): enemies, things, plants, explosions.
class Board {
    float x, y, z;          // where it stands: the middle of its lower edge. If round: its middle
    float w, h;             // how large (0: from the other one, by the shape of the picture. Both: 1 high)
    int sx, sy, sw, sh;     // the part of the texture, in pixels, as a sprites.Part has it (sw, sh 0: all of it)
    bool flip;              // left and right the other way round
    bool round;             // turns up and down, too: explosions, flares. If not, it stays upright
    float spin;             // round: turned like a clock's hand, in degrees
}

class ModelPart {
    string name;
    Mesh mesh;
    Material material;
}

class Model {
    ModelPart[] parts;
}

extern Material  material(int r, int g, int b);     // lit, opaque, a little shine
extern Material  textured(Texture t);
// Colour, bumps and light: what textures.maps() or load_texture() gives. Any of them can be null.
Material mapped(Texture color, Texture normal, Texture glow = null) {
    Material m = color == null ? material(255, 255, 255) : textured(color);
    m.normal_map = normal;
    m.glow_map = glow;
    return m;
}
// Modern PBR. ORM packs ambient occlusion, roughness and metallic in R/G/B.
// Normal, AO, height and emissive maps are optional.
Material mapped_pbr(Texture albedo, Texture orm, Texture normal = null, Texture ao = null, Texture height = null, Texture emissive = null) {
    Material m = albedo == null ? material(255, 255, 255) : textured(albedo);
    m.pbr = true;
    m.roughness = 0.5;
    m.metallic = 0.0;
    m.ior = 1.5;
    m.clearcoat = 0.0;
    m.clearcoat_roughness = 0.08;
    m.orm_map = orm;
    m.normal_map = normal;
    m.ao_map = ao;
    m.height_map = height;
    m.height_scale = height == null ? 0.0 : 0.05;
    m.emissive_map = emissive;
    return m;
}
extern Transform at(float x, float y, float z);
// Turned so that its front (-z, as an unturned camera looks) points along
// dx dy dz, and its top as near to ux uy uz as that allows.
extern Transform facing(float x, float y, float z, float dx, float dy, float dz,
                        float ux = 0.0, float uy = 1.0, float uz = 0.0);

// meshes, centred on the origin
extern Mesh  cube(float size);
extern Mesh  box(float w, float h, float d);
extern Mesh  plane(float w, float d, float uv_repeat);  // flat on y = 0, facing up
extern Mesh  sphere(float radius, int segments);         // segments around (16..64)
extern Mesh  cylinder(float radius, float height, int segments);
extern Mesh  cone(float radius, float height, int segments);                     // point up
extern Mesh  ring(float inner, float outer, int segments);                       // flat on y = 0, facing up
extern Mesh  torus(float radius, float tube, int segments, int sides = 12);     // lying down; radius to the tube's middle
extern Mesh  capsule(float radius, float height, int segments);                  // height with the round ends
extern Mesh  mesh(float[] vertices, int[] indices);      // 12 floats a vertex:
                                                          //   x y z  nx ny nz  u v  r g b a (0..1)
extern void  update_mesh(Mesh m, float[] vertices);      // replaces vertex buffer in place (same vertex count)
extern Mesh!  load_obj(string path);                     // Wavefront .obj
extern Mesh!  load_gltf_mesh(string path);               // glTF 2.0 (.gltf/.glb), flattened to one Mesh
extern Model! load_gltf(string path, bool maps = false); // glTF 2.0 (.gltf/.glb), preserving parts, materials & textures;
                                                          //   with maps also what it has of normal and glow maps
extern void   draw_model(Model m, Transform t);
extern void   draw_model_matrix(Model m, float[] matrix);
extern void   free_model(Model m);
extern void   free_mesh(Mesh m);

// Makes a mesh piece by piece, in many colours:
//     g3d.Builder b = g3d.Builder{};
//     b.color(255, 80, 200);
//     b.quad(0,0,0,  1,0,0,  1,1,0,  0,1,0);
//     g3d.Mesh m = b.mesh();
class Builder {
    float[] vertices;
    int[] indices;
    bool colored;           // false: white
    float r, g, b, a;

    // for the vertices added after it, 0..255
    void color(int red, int green, int blue, int alpha = 255) {
        colored = true;
        r = float(red) / 255.0; g = float(green) / 255.0; b = float(blue) / 255.0; a = float(alpha) / 255.0;
    }
    // a corner and its normal; gives its index
    int vertex(float x, float y, float z, float nx, float ny, float nz, float u = 0.0, float v = 0.0) {
        vertices.push(x); vertices.push(y); vertices.push(z);
        vertices.push(nx); vertices.push(ny); vertices.push(nz);
        vertices.push(u); vertices.push(v);
        if (!colored) color(255, 255, 255);
        vertices.push(r); vertices.push(g); vertices.push(b); vertices.push(a);
        return vertices.len / 12 - 1;
    }
    // three corners, in any order: seen from the side their normals point to
    void triangle(int i, int j, int k) {
        int p = i * 12; int q = j * 12; int s = k * 12;
        float ax = vertices[q] - vertices[p]; float ay = vertices[q + 1] - vertices[p + 1]; float az = vertices[q + 2] - vertices[p + 2];
        float bx = vertices[s] - vertices[p]; float by = vertices[s + 1] - vertices[p + 1]; float bz = vertices[s + 2] - vertices[p + 2];
        float facing = (ay * bz - az * by) * (vertices[p + 3] + vertices[q + 3] + vertices[s + 3])
                     + (az * bx - ax * bz) * (vertices[p + 4] + vertices[q + 4] + vertices[s + 4])
                     + (ax * by - ay * bx) * (vertices[p + 5] + vertices[q + 5] + vertices[s + 5]);
        indices.push(i);
        if (facing < 0.0) { indices.push(k); indices.push(j); }
        else { indices.push(j); indices.push(k); }
    }
    // a flat triangle with corners of its own, counter-clockwise as seen from its front
    void face(float x1, float y1, float z1, float x2, float y2, float z2, float x3, float y3, float z3) {
        float ax = x2 - x1; float ay = y2 - y1; float az = z2 - z1;
        float bx = x3 - x1; float by = y3 - y1; float bz = z3 - z1;
        float nx = ay * bz - az * by; float ny = az * bx - ax * bz; float nz = ax * by - ay * bx;
        float len = sqrt(nx * nx + ny * ny + nz * nz);
        if (len == 0.0) return;
        nx /= len; ny /= len; nz /= len;
        int i = vertex(x1, y1, z1, nx, ny, nz, 0.0, 1.0);
        vertex(x2, y2, z2, nx, ny, nz, 1.0, 1.0);
        vertex(x3, y3, z3, nx, ny, nz, 1.0, 0.0);
        indices.push(i); indices.push(i + 1); indices.push(i + 2);
    }
    // the same with four corners
    void quad(float x1, float y1, float z1, float x2, float y2, float z2,
              float x3, float y3, float z3, float x4, float y4, float z4) {
        // the diagonals: right even if two corners are the same
        float ax = x3 - x1; float ay = y3 - y1; float az = z3 - z1;
        float bx = x4 - x2; float by = y4 - y2; float bz = z4 - z2;
        float nx = ay * bz - az * by; float ny = az * bx - ax * bz; float nz = ax * by - ay * bx;
        float len = sqrt(nx * nx + ny * ny + nz * nz);
        if (len == 0.0) return;
        nx /= len; ny /= len; nz /= len;
        int i = vertex(x1, y1, z1, nx, ny, nz, 0.0, 1.0);
        vertex(x2, y2, z2, nx, ny, nz, 1.0, 1.0);
        vertex(x3, y3, z3, nx, ny, nz, 1.0, 0.0);
        vertex(x4, y4, z4, nx, ny, nz, 0.0, 0.0);
        indices.push(i); indices.push(i + 1); indices.push(i + 2);
        indices.push(i); indices.push(i + 2); indices.push(i + 3);
    }
    void clear() { vertices.clear(); indices.clear(); }
    Mesh mesh() { return make_mesh(this); }
}
Mesh make_mesh(Builder b) { return mesh(b.vertices, b.indices); }

// a pass: lights and fog reset to the defaults at every begin
extern void  begin(gpu.Target t, Camera c, int r, int g, int b);   // clears to the colour
extern void  begin_keep(gpu.Target t, Camera c);                     // draws over what's there
// What a flat mirror at this height shows, to give to a material as .mirror: draw
// the scene in it, then the same scene in a pass of its own. Things below aren't drawn,
// nor is what has this target as its mirror.
extern void  begin_mirror(gpu.Target t, Camera c, float height, int r, int g, int b);
// Shadows of the sun. First draw what casts them, as the sun sees it: a square of size
// units around x y z, and what is up to four times that far towards the sun.
//     gpu.Target dark = try g3d.shadow_target(2048);
//     g3d.begin_shadow(dark, -0.5, -1, -0.3, 0, 0, 0, 40);     // the direction of sun()
//     draw_scene();
//     g3d.end();
// Then call shadows() in the pass that shows the scene, before the things they fall on.
// See-through things, lines and particles cast none.
extern gpu.Target! shadow_target(int size);                      // size x size pixels: 1024 to 4096
extern void  begin_shadow(gpu.Target t, float dx, float dy, float dz, float x, float y, float z, float size);
extern void  shadows(gpu.Target t, float strength = 1.0, float soft = 0.0);   // soft: width of their edges, in units (0: as sharp as can be)
// The world all around, for .reflect: a picture twice as wide as high, with the horizon
// in its middle. Without it things reflect the sky colour of begin(). Mipmaps make blur
// smooth. visible: also draws it as the sky; call it right after begin() then.
extern void  environment(Texture panorama, float strength = 1.0, bool visible = false);
// A sky without a picture. draw_sky: what the camera sees of it, right after begin(). paint_sky: all of
// it as a panorama for environment(), before begin(): gpu.create_target(512, 256, 1) is enough for that.
extern void  draw_sky(Sky s, float time);
extern void  paint_sky(gpu.Target t, Sky s, float time);
// On all that is lit, in this pass, from here on. null: nothing any more.
extern void  coat(Coat c);
extern void  wet(float amount, float puddles = 0.0);              // both 0..1: darker, shining, and pools on flat ground
// Draw it after everything solid, in every pass but begin_shadow's. Not in its own mirror, which is left out.
extern void  draw_water(Mesh m, Transform t, Water w, float time);
extern void  splash(float x, float z, float time, float size = 1.0);   // rings that spread from here. The last 8 are seen
extern void  sun(float dx, float dy, float dz, int r, int g, int b, float intensity);  // the direction it shines
extern void  ambient(int r, int g, int b, float intensity);
extern void  point_light(float x, float y, float z, int r, int g, int b, float intensity, float range);  // up to 8
extern void  fog(int r, int g, int b, float start, float end);
extern void  draw(Mesh m, Transform t, Material mat);
extern void  draw_matrix(Mesh m, float[] matrix, Material mat);
// Light falls on it as on something round. What is clear in the picture is left out, also of its shadow.
extern void  billboard(Board b, Material mat);
// See-through things have to be drawn from far to near. After sort() they wait, and sorted() draws
// them in that order; end() does it, too. Solid things don't wait. Each mesh is as far away as its
// middle, so large ones that go through each other are better cut into pieces.
extern void  sort();
extern void  sorted();

// Many copies of one mesh, drawn at once: grass, trees, stones, a crowd. 8 floats for each:
//     x y z  yaw  size  r g b        yaw in degrees, colours 0..1 (they multiply the mesh's)
// sway: how far the top goes in the wind(), as a share of its height. It then also bends away
// from what press() gives. fade: how far they are seen; they shrink away before it (0: anywhere).
// What is outside the picture is skipped as a whole, so make one Copies for each piece of land.
extern Copies copies(float[] places);
extern void  draw_copies(Mesh m, Copies c, Material mat, float sway = 0.0, float fade = 0.0);
extern void  free_copies(Copies c);
// These stay as they are for all passes, until they are called again.
extern void  wind(float dx, float dz, float strength, float time);   // where it blows to; 0 still, 1 fresh
extern void  press(int i, float x, float y, float z, float radius);  // i: 0 to 7. radius 0: nobody there
extern void  line(float x1, float y1, float z1, float x2, float y2, float z2, int r, int g, int b);
extern void  grid(float size, int cells, int r, int g, int b);   // on the ground, centred
extern void  end();

// where a point lands in the target, in pixels: {x, y}, or {-1, -1} if it's behind the camera
extern float[] project(Camera c, gpu.Target t, float x, float y, float z);

// What was drawn since stats() was last asked: how many draw calls, how many were left out because nothing of
// them is in the picture (that is always so, also for shadows and mirrors), and the triangles.
class Stats { int drawn, skipped, triangles; }
extern Stats stats();

// matrices for your own shaders (sdl:gpu) in a g3d pass: 16 floats, column-major
extern float[] view_projection(Camera c, gpu.Target t);
extern float[] model_matrix(Transform t);
extern float[] mvp(Camera c, gpu.Target t, Transform model);
`

@(private) MESH_VERT :: #load("shaders/mesh.vert.spv")
@(private) COPIES_VERT :: #load("shaders/copies.vert.spv")
@(private) WATER_VERT :: #load("shaders/water.vert.spv")
@(private) WATER_FRAG :: #load("shaders/water.frag.spv")
@(private) MESH_FRAG :: #load("shaders/mesh.frag.spv")
@(private) SURFACE_FRAG :: #load("shaders/surface.frag.spv")
@(private) SCREEN_VERT :: #load("shaders/screen.vert.spv")
@(private) SKY_FRAG :: #load("shaders/sky.frag.spv")
@(private) HEAVENS_FRAG :: #load("shaders/heavens.frag.spv")

@(private) Mat4 :: matrix[4, 4]f32
@(private) Vec3 :: [3]f32

@(private) FLOATS_PER_VERTEX :: 12

@(private)
Object_UBO :: struct {
	mvp, model, normal: Mat4,
}

// Of shaders/water.vert and water.frag
@(private)
Waves_UBO :: struct {
	view_projection, model: Mat4,
	waves, way:             [4]f32,
}
@(private)
Water_UBO :: struct {
	waves, way, deep, shallow, mirror, sky, ground: [4]f32,
	sun:    Mat4,
	shadow: [4]f32,
	rings:  [8][4]f32,
}

// Of shaders/heavens.frag
@(private)
Heavens_UBO :: struct {
	to_world: Mat4,
	mode, zenith, horizon, ground, sun_at, sun, glow, moon_at, moon, stars, nebula, cloud, shade, flash: [4]f32,
}

// Of shaders/copies.vert
@(private)
Copies_UBO :: struct {
	view_projection: Mat4,
	eye, wind, look: [4]f32,
	press:           [8][4]f32,
}

@(private)
Copies_Data :: struct {
	buf:      int, // gpu.buffers id
	count:    u32,
	low, high: Vec3, // where their roots are
	size:     f32,  // of the biggest
}

// std140: every member is a vec4.
@(private)
Scene_UBO :: struct {
	light_dir, light_color, ambient, camera_pos, fog_color, fog_range: [4]f32,
	point_pos:   [8][4]f32,
	point_color: [8][4]f32,
	counts:      [4]f32,
}

@(private)
Material_UBO :: struct {
	color, params: [4]f32,
}

// What only shaders/surface.frag has, for materials with maps or reflections.
@(private)
Surface_UBO :: struct {
	maps, glow, slide, mirror, sky, ground: [4]f32,
	sun:                                    Mat4,
	shadow, sun_scale:                      [4]f32,
	coat, coat_on, wet:                     [4]f32,
	pbr, height, emissive:                  [4]f32,
}

@(private)
Sky_UBO :: struct {
	to_world: Mat4,
	strength: [4]f32,
}

@(private)
Mesh_Data :: struct {
	vbuf, ibuf:   int, // gpu.buffers ids
	indices:      u32,
	vertex_count: u32,
	used:         bool,
	reach, top:   f32, // how far its vertices are from the origin, and the height of the highest
	middle, half: Vec3, // the box around it
}

// All that one draw call needs. See-through ones may wait for g3d.sorted().
@(private)
Drawing :: struct {
	vbuf, ibuf:            int, // gpu.buffers ids
	indices, count:        u32,
	pipeline:              int, // gpu.pipelines id
	place, model, normal:  Mat4, // where it is seen; where the light finds it
	color, params:         [4]f32,
	tex, around:           ^SDL.GPUTexture,
	smooth, clamped:       bool,
	surface:               Surface,
	shadow:                int, // gpu.targets index + 1
	copies:                int, // gpu.buffers id, or 0
	copies_u:              Copies_UBO,
	depth:                 f32, // from the eye
}

// What the last draw call of draw_mesh left behind on the GPU, so that the next one only sends what differs.
// g3d_lost forgets it.
@(private)
Bound :: struct {
	pipeline: ^SDL.GPUGraphicsPipeline, // nil: nothing is known
	material: Material_UBO,
	surface:  Surface_UBO,
	surfaced: bool,                     // `surface` was sent since the pipeline was bound
}

@(private)
G3D :: struct {
	ready:              bool,
	vert, frag:         ^SDL.GPUShader,
	solid, alpha, wire, lines: int, // gpu.pipelines ids

	// made when a material or environment() first needs them
	surface, screen, sky_frag, heavens_frag: ^SDL.GPUShader,
	surface_solid, surface_alpha, surface_wire, sky, heavens: int,
	meshes:             [dynamic]Mesh_Data,
	copies:             [dynamic]Copies_Data,
	copies_vert:        ^SDL.GPUShader,
	copied:             [dynamic][2]int, // gpu.pipelines ids: one for a mesh, and the same for copies of it
	wind:               [4]f32,          // see Copies_UBO
	coat, coat_on, wet: [4]f32,          // see Surface_UBO; of this pass
	water_vert, water_frag: ^SDL.GPUShader,
	water:              int,             // gpu.pipelines id
	rings:              [8][4]f32,       // see Water_UBO
	ring:               int,             // the next one
	press:              [8][4]f32,
	watcher:            Vec3,            // the eye of the last pass that wasn't begin_shadow's

	// the pass
	active:             bool,
	view, proj, viewproj: Mat4,
	eye:                Vec3,
	sky_color:          [4]f32,
	around:             ^SDL.GPUTexture, // of environment()
	around_id:          int,             // its number in core.odin's textures
	around_strength:    f32,
	casting:            bool,            // a pass of begin_shadow
	cuts:               bool,            // a pass of begin_mirror, whose near plane is the mirror
	shadow:             int,             // of shadows(): gpu.targets index + 1
	shadow_strength, shadow_soft: f32,
	to_world:           Mat4,            // from the screen to directions
	scene:              Scene_UBO,
	scene_dirty:        bool,
	bound:              Bound,
	materials:          Reader(Material_Field),
	transforms:         Reader(Transform_Field),
	drawn, skipped, triangles: int,      // for stats()
	sorting:            bool,            // after sort()
	held:               [dynamic]Drawing,
	boards:             map[[7]int]int,  // meshes ids: the picture's size, the part of it, and whether it is round
	line_data:          [dynamic]f32,
	line_buffer:        int,        // gpu.buffers id
}

@(private)
g3d: G3D

@(private)
register_g3d :: proc(vm: ^loki.VM) {
	loki.vm_add_module(vm, "sdl:g3d", G3D_MODULE)

	loki.vm_bind(vm, "g3d.material", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		m := loki.vm_new_struct(vm, "g3d.Material")
		loki.struct_set(m, "r", loki.int_value(a[0].i))
		loki.struct_set(m, "g", loki.int_value(a[1].i))
		loki.struct_set(m, "b", loki.int_value(a[2].i))
		loki.struct_set(m, "a", loki.int_value(255))
		loki.struct_set(m, "smooth", loki.bool_value(true))
		loki.struct_set(m, "specular", loki.float_value(0.3))
		loki.struct_set(m, "shininess", loki.float_value(32))
		loki.struct_set(m, "pbr", loki.bool_value(false))
		loki.struct_set(m, "roughness", loki.float_value(0.5))
		loki.struct_set(m, "metallic", loki.float_value(0.0))
		loki.struct_set(m, "ior", loki.float_value(1.5))
		loki.struct_set(m, "clearcoat", loki.float_value(0.0))
		loki.struct_set(m, "clearcoat_roughness", loki.float_value(0.08))
		loki.struct_set(m, "height_scale", loki.float_value(0.0))
		return m
	})
	loki.vm_bind(vm, "g3d.textured", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		m := loki.vm_new_struct(vm, "g3d.Material")
		for f in ([]string{"r", "g", "b", "a"}) do loki.struct_set(m, f, loki.int_value(255))
		loki.vm_retain(vm, a[0]) // struct_set takes a reference; the argument is borrowed
		loki.struct_set(m, "texture", a[0])
		loki.struct_set(m, "smooth", loki.bool_value(true))
		loki.struct_set(m, "specular", loki.float_value(0.2))
		loki.struct_set(m, "shininess", loki.float_value(32))
		loki.struct_set(m, "pbr", loki.bool_value(false))
		loki.struct_set(m, "roughness", loki.float_value(0.5))
		loki.struct_set(m, "metallic", loki.float_value(0.0))
		loki.struct_set(m, "ior", loki.float_value(1.5))
		loki.struct_set(m, "clearcoat", loki.float_value(0.0))
		loki.struct_set(m, "clearcoat_roughness", loki.float_value(0.08))
		loki.struct_set(m, "height_scale", loki.float_value(0.0))
		return m
	})
	loki.vm_bind(vm, "g3d.mapped_pbr", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		m := loki.vm_new_struct(vm, "g3d.Material")
		for f in ([]string{"r", "g", "b", "a"}) do loki.struct_set(m, f, loki.int_value(255))
		loki.struct_set(m, "smooth", loki.bool_value(true))
		loki.struct_set(m, "specular", loki.float_value(0.5))
		loki.struct_set(m, "shininess", loki.float_value(64))
		loki.struct_set(m, "pbr", loki.bool_value(true))
		loki.struct_set(m, "roughness", loki.float_value(0.5))
		loki.struct_set(m, "metallic", loki.float_value(0.0))
		loki.struct_set(m, "ior", loki.float_value(1.5))
		loki.struct_set(m, "clearcoat", loki.float_value(0.0))
		loki.struct_set(m, "clearcoat_roughness", loki.float_value(0.08))
		loki.struct_set(m, "height_scale", loki.float_value(0.05))
		fields := []string{"texture","orm_map","normal_map","ao_map","height_map","emissive_map"}
		for i in 0..<len(a) {
			if i >= len(fields) do break
			if i == 0 || i == 1 || i == 2 || i == 3 || i == 4 || i == 5 {
				if a[i].kind == .Struct {
					loki.vm_retain(vm, a[i])
					loki.struct_set(m, fields[i], a[i])
				}
			}
		}
		return m
	})
	loki.vm_bind(vm, "g3d.at", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		t := loki.vm_new_struct(vm, "g3d.Transform")
		loki.struct_set(t, "x", loki.float_value(loki.as_float(a[0])))
		loki.struct_set(t, "y", loki.float_value(loki.as_float(a[1])))
		loki.struct_set(t, "z", loki.float_value(loki.as_float(a[2])))
		return t
	})

	loki.vm_bind(vm, "g3d.facing", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		t := loki.vm_new_struct(vm, "g3d.Transform")
		yaw, pitch, roll := angles_facing({num(a[3]), num(a[4]), num(a[5])}, {num(a[6]), num(a[7]), num(a[8])})
		fields := [6]string{"x", "y", "z", "yaw", "pitch", "roll"}
		values := [6]f64{loki.as_float(a[0]), loki.as_float(a[1]), loki.as_float(a[2]), f64(yaw), f64(pitch), f64(roll)}
		for f, i in fields do loki.struct_set(t, f, loki.float_value(values[i]))
		return t
	})

	bind_main(vm, "g3d.cube", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		s := num(a[0])
		return mesh_handle(vm, make_box(s, s, s))
	})
	bind_main(vm, "g3d.box", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return mesh_handle(vm, make_box(num(a[0]), num(a[1]), num(a[2])))
	})
	bind_main(vm, "g3d.plane", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return mesh_handle(vm, make_plane(num(a[0]), num(a[1]), num(a[2])))
	})
	bind_main(vm, "g3d.sphere", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return mesh_handle(vm, make_sphere(num(a[0]), int(clamp(a[1].i, 4, 256))))
	})
	bind_main(vm, "g3d.cylinder", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return mesh_handle(vm, make_cylinder(num(a[0]), num(a[1]), int(clamp(a[2].i, 3, 256))))
	})
	bind_main(vm, "g3d.cone", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return mesh_handle(vm, make_cone(num(a[0]), num(a[1]), int(clamp(a[2].i, 3, 256))))
	})
	bind_main(vm, "g3d.ring", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return mesh_handle(vm, make_ring(num(a[0]), num(a[1]), int(clamp(a[2].i, 3, 256))))
	})
	bind_main(vm, "g3d.torus", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return mesh_handle(vm, make_torus(num(a[0]), num(a[1]), int(clamp(a[2].i, 3, 256)), int(clamp(a[3].i, 3, 256))))
	})
	bind_main(vm, "g3d.capsule", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return mesh_handle(vm, make_capsule(num(a[0]), num(a[1]), int(clamp(a[2].i, 4, 256))))
	})
	bind_main(vm, "g3d.mesh", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		b: Builder
		b.verts = make([dynamic]f32, context.temp_allocator)
		b.idx = make([dynamic]u32, context.temp_allocator)
		append(&b.verts, ..floats_of(a[0]))
		append(&b.idx, ..u32s_of(a[1]))
		if len(b.verts) % FLOATS_PER_VERTEX != 0 {
			loki.vm_raise(vm, "g3d.mesh: vertices must have 12 floats each (got %d floats)", len(b.verts))
			return {}
		}
		n := u32(len(b.verts) / FLOATS_PER_VERTEX)
		for i in b.idx {
			if i >= n {
				loki.vm_raise(vm, "g3d.mesh: index %d is past the last vertex (%d)", i, n - 1)
				return {}
			}
		}
		return mesh_handle(vm, b)
	})
	bind_main(vm, "g3d.load_obj", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		data := load_file(vm, a[0])
		if data == nil do return load_failed(vm, a[0])
		defer SDL.free(raw_data(data))
		b, ok := parse_obj(string(data))
		if !ok do return loki.vm_fail(vm, .Invalid, "%s: not a usable .obj model", loki.as_string(a[0]))
		return mesh_handle(vm, b)
	})
	bind_main(vm, "g3d.update_mesh", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if no_gpu(vm) do return {}
		id := handle_id(a[0])
		if id < 1 || id > len(g3d.meshes) || !g3d.meshes[id - 1].used {
			loki.vm_raise(vm, "g3d.update_mesh: invalid or freed mesh")
			return {}
		}
		m := &g3d.meshes[id - 1]
		verts := floats_of(a[1])
		want := int(m.vertex_count) * FLOATS_PER_VERTEX
		if len(verts) != want {
			loki.vm_raise(vm, "g3d.update_mesh: expected %d floats (%d vertices), got %d", want, m.vertex_count, len(verts))
			return {}
		}
		draw_held()
		update_buffer(&gpu.buffers[m.vbuf - 1], raw_data(verts), u32(len(verts) * 4))
		measure(m, verts)
		return {}
	})
	register_gltf(vm)
	bind_main(vm, "g3d.free_mesh", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		id := handle_id(a[0])
		if id >= 1 && id <= len(g3d.meshes) && g3d.meshes[id - 1].used {
			free_mesh(&g3d.meshes[id - 1])
		}
		return {}
	})

	bind_main(vm, "g3d.begin", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		sky := SDL.FColor{f32(byte_of(a[2])) / 255, f32(byte_of(a[3])) / 255, f32(byte_of(a[4])) / 255, 1}
		g3d_begin(vm, a[0], a[1], true, sky)
		return {}
	})
	bind_main(vm, "g3d.begin_keep", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		g3d_begin(vm, a[0], a[1], false, {})
		return {}
	})
	bind_main(vm, "g3d.begin_mirror", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		sky := SDL.FColor{f32(byte_of(a[3])) / 255, f32(byte_of(a[4])) / 255, f32(byte_of(a[5])) / 255, 1}
		g3d_begin(vm, a[0], a[1], true, sky)
		if g3d.active do g3d_mirror(num(a[2]))
		return {}
	})
	bind_main(vm, "g3d.shadow_target", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if no_gpu(vm) do return {}
		size := u32(clamp(a[0].i, 16, 16384))
		id := create_target(size, size, 1, 0, shadow = true)
		if id == 0 do return loki.vm_fail(vm, .Failed, "shadow_target: %s", string(SDL.GetError()))
		return target_handle(vm, id)
	})
	bind_main(vm, "g3d.begin_shadow", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		id := shadow_target_id(vm, a[0])
		if id == 0 || !g3d_ensure(vm) do return {}
		dir := linalg.normalize0(Vec3{num(a[1]), num(a[2]), num(a[3])})
		if dir == {} do dir = {0, -1, 0}
		size := max(num(a[7]), 0.001)
		if !begin_pass(vm, id, true, {1, 1, 1, 1}) do return {}

		// Moves in whole pixels of the picture, or edges would crawl when the middle moves.
		turned := look_at({}, dir)
		t := &gpu.targets[id - 1]
		pixel := size / f32(t.w)
		middle := turned * [4]f32{num(a[4]), num(a[5]), num(a[6]), 1}
		middle.x = math.floor(middle.x / pixel) * pixel
		middle.y = math.floor(middle.y / pixel) * pixel
		reach := size * 4
		view := turned
		view[0, 3], view[1, 3], view[2, 3] = -middle.x, -middle.y, -middle.z - reach
		watcher := g3d.watcher
		g3d_open(view, orthographic(size, 1, 0, reach * 2), dir * -reach)
		g3d.casting = true
		g3d.watcher = watcher
		t.sun = g3d.viewproj
		t.sun_across, t.sun_along = size, reach * 2
		return {}
	})
	bind_main(vm, "g3d.shadows", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !in_g3d(vm) do return {}
		g3d.shadow = 0
		if a[0].kind != .Struct || g3d.casting do return {}
		id := shadow_target_id(vm, a[0])
		if id == 0 do return {}
		if gpu.targets[id - 1].sun_across == 0 do return {} // nothing drawn in it so far
		g3d.shadow = id
		g3d.shadow_strength, g3d.shadow_soft = clamp(num(a[1]), 0, 1), max(num(a[2]), 0)
		return {}
	})
	bind_main(vm, "g3d.environment", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !in_g3d(vm) do return {}
		g3d.around = nil
		if a[0].kind != .Struct || g3d.casting do return {}
		g3d.around = gpu_texture_of(vm, a[0])
		g3d.around_id = handle_id(a[0])
		g3d.around_strength = max(num(a[1]), 0)
		if g3d.around != nil && a[2].b do draw_sky(vm)
		return {}
	})
	bind_main(vm, "g3d.draw_sky", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !in_g3d(vm) || g3d.casting do return {}
		if a[0].kind != .Struct {
			loki.vm_raise(vm, "g3d.draw_sky: the sky is null")
			return {}
		}
		p := heavens_pipeline(vm, pass_samples())
		if p == nil do return {}
		SDL.BindGPUGraphicsPipeline(gpu.pass, p)
		u := heavens_of(a[0], num(a[1]))
		u.to_world = g3d.to_world
		SDL.PushGPUFragmentUniformData(gpu.cmd, 0, &u, size_of(u))
		SDL.DrawGPUPrimitives(gpu.pass, 3, 1, 0, 0)
		g3d_lost()
		return {}
	})
	bind_main(vm, "g3d.paint_sky", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		id := handle_id(a[0])
		if no_gpu(vm) || !target_valid(vm, id) do return {}
		if a[1].kind != .Struct {
			loki.vm_raise(vm, "g3d.paint_sky: the sky is null")
			return {}
		}
		if gpu.pass != nil {
			loki.vm_raise(vm, "g3d.paint_sky: a pass is still open (call end() first)")
			return {}
		}
		if !g3d_ensure(vm) do return {}
		if !paint_heavens(vm, &gpu.targets[id - 1], heavens_of(a[1], num(a[2]))) && !vm.failed {
			loki.vm_raise(vm, "g3d.paint_sky: %s", string(SDL.GetError()))
		}
		return {}
	})
	bind_main(vm, "g3d.coat", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !in_g3d(vm) do return {}
		g3d.coat = {}
		if a[0].kind != .Struct do return {}
		c := a[0]
		steep, size := field_f(c, "steep"), field_f(c, "size")
		g3d.coat = {f32(field_i(c, "r")) / 255, f32(field_i(c, "g")) / 255, f32(field_i(c, "b")) / 255, clamp(field_f(c, "amount"), 0, 1)}
		g3d.coat_on = {1 - clamp(steep if steep > 0 else 0.6, 0, 1), field_f(c, "from"), max(field_f(c, "over"), 0), max(field_f(c, "shine"), 0)}
		g3d.wet.z = 1 / (size if size > 0 else 1.5)
		return {}
	})
	bind_main(vm, "g3d.wet", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !in_g3d(vm) do return {}
		g3d.wet.x, g3d.wet.y = clamp(num(a[0]), 0, 1), clamp(num(a[1]), 0, 1)
		return {}
	})
	loki.vm_bind(vm, "g3d.splash", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		g3d.rings[g3d.ring] = {num(a[0]), num(a[1]), num(a[2]), max(num(a[3]), 0)}
		g3d.ring = (g3d.ring + 1) % len(g3d.rings)
		return {}
	}, thread_safe = false)
	bind_main(vm, "g3d.draw_water", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !in_g3d(vm) do return {}
		id := handle_id(a[0])
		if id < 1 || id > len(g3d.meshes) || !g3d.meshes[id - 1].used {
			loki.vm_raise(vm, "invalid or freed mesh")
			return {}
		}
		if a[2].kind != .Struct {
			loki.vm_raise(vm, "g3d.draw_water: the water is null")
			return {}
		}
		if !g3d.casting do draw_water(vm, &g3d.meshes[id - 1], transform_matrix(a[1]), a[2], num(a[3]))
		return {}
	})
	bind_main(vm, "g3d.sun", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !in_g3d(vm) do return {}
		d := linalg.normalize0(Vec3{num(a[0]), num(a[1]), num(a[2])})
		g3d.scene.light_dir = {d.x, d.y, d.z, 0}
		g3d.scene.light_color = colour4(a[3], a[4], a[5], num(a[6]))
		g3d.scene_dirty = true
		return {}
	})
	bind_main(vm, "g3d.ambient", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !in_g3d(vm) do return {}
		g3d.scene.ambient = colour4(a[0], a[1], a[2], num(a[3]))
		g3d.scene_dirty = true
		return {}
	})
	bind_main(vm, "g3d.point_light", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !in_g3d(vm) do return {}
		n := int(g3d.scene.counts.x)
		if n >= 8 {
			loki.vm_raise(vm, "g3d.point_light: at most 8 point lights per pass")
			return {}
		}
		g3d.scene.point_pos[n] = {num(a[0]), num(a[1]), num(a[2]), max(num(a[7]), 0.001)}
		g3d.scene.point_color[n] = colour4(a[3], a[4], a[5], num(a[6]))
		g3d.scene.counts.x = f32(n + 1)
		g3d.scene_dirty = true
		return {}
	})
	bind_main(vm, "g3d.fog", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !in_g3d(vm) do return {}
		g3d.scene.fog_color = colour4(a[0], a[1], a[2], 1)
		g3d.scene.fog_color.w = 1 // on
		g3d.scene.fog_range = {num(a[3]), num(a[4]), 0, 0}
		g3d.scene_dirty = true
		return {}
	})
	bind_main(vm, "g3d.draw", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !in_g3d(vm) do return {}
		id := handle_id(a[0])
		if id < 1 || id > len(g3d.meshes) || !g3d.meshes[id - 1].used {
			loki.vm_raise(vm, "invalid or freed mesh")
			return {}
		}
		draw_mesh(vm, &g3d.meshes[id - 1], transform_matrix(a[1]), a[2])
		return {}
	})
	bind_main(vm, "g3d.draw_matrix", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !in_g3d(vm) do return {}
		id := handle_id(a[0])
		if id < 1 || id > len(g3d.meshes) || !g3d.meshes[id - 1].used {
			loki.vm_raise(vm, "invalid or freed mesh")
			return {}
		}
		mat4, ok := matrix_from_slice(vm, a[1])
		if !ok do return {}
		draw_mesh(vm, &g3d.meshes[id - 1], mat4, a[2])
		return {}
	})
	bind_main(vm, "g3d.billboard", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !in_g3d(vm) do return {}
		if a[0].kind != .Struct {
			loki.vm_raise(vm, "g3d.billboard: the board is null")
			return {}
		}
		draw_board(vm, a[0], a[1])
		return {}
	})
	loki.vm_bind(vm, "g3d.stats", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		out := loki.vm_new_struct(vm, "g3d.Stats")
		loki.struct_set(out, "drawn", loki.int_value(i64(g3d.drawn)))
		loki.struct_set(out, "skipped", loki.int_value(i64(g3d.skipped)))
		loki.struct_set(out, "triangles", loki.int_value(i64(g3d.triangles)))
		g3d.drawn, g3d.skipped, g3d.triangles = 0, 0, 0
		return out
	}, thread_safe = false)
	bind_main(vm, "g3d.sort", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if in_g3d(vm) do g3d.sorting = true
		return {}
	})
	bind_main(vm, "g3d.sorted", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !in_g3d(vm) do return {}
		draw_held()
		g3d.sorting = false
		return {}
	})
	bind_main(vm, "g3d.copies", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if no_gpu(vm) do return {}
		places := floats_of(a[0])
		if len(places) % 8 != 0 {
			loki.vm_raise(vm, "g3d.copies: every copy needs 8 floats (got %d floats)", len(places))
			return {}
		}
		c := Copies_Data{count = u32(len(places) / 8), low = 1e30, high = -1e30}
		for i := 0; i < len(places); i += 8 {
			at := Vec3{places[i], places[i + 1], places[i + 2]}
			c.low, c.high = linalg.min(c.low, at), linalg.max(c.high, at)
			places[i + 3] = math.to_radians(places[i + 3])
			c.size = max(c.size, abs(places[i + 4]))
		}
		c.buf = create_buffer({.VERTEX}, raw_data(places), u32(len(places) * 4))
		id := 0
		for x, i in g3d.copies do if x.buf == 0 { id = i + 1; g3d.copies[i] = c; break }
		if id == 0 {
			append(&g3d.copies, c)
			id = len(g3d.copies)
		}
		h := loki.vm_new_struct(vm, "g3d.Copies")
		loki.struct_set(h, "id", loki.int_value(i64(id)))
		loki.struct_set(h, "count", loki.int_value(i64(c.count)))
		return h
	})
	bind_main(vm, "g3d.free_copies", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		id := handle_id(a[0])
		if id < 1 || id > len(g3d.copies) || g3d.copies[id - 1].buf == 0 do return {}
		draw_held()
		free_buffer(&gpu.buffers[g3d.copies[id - 1].buf - 1])
		g3d.copies[id - 1] = {}
		return {}
	})
	bind_main(vm, "g3d.draw_copies", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !in_g3d(vm) do return {}
		id, many := handle_id(a[0]), handle_id(a[1])
		if id < 1 || id > len(g3d.meshes) || !g3d.meshes[id - 1].used {
			loki.vm_raise(vm, "invalid or freed mesh")
			return {}
		}
		if many < 1 || many > len(g3d.copies) || g3d.copies[many - 1].buf == 0 {
			loki.vm_raise(vm, "invalid or freed copies")
			return {}
		}
		m, c := &g3d.meshes[id - 1], &g3d.copies[many - 1]
		sway, fade := max(num(a[3]), 0), max(num(a[4]), 0)
		if c.count == 0 do return {}
		if !copies_seen(m, c, fade) {
			g3d.skipped += 1
			return {}
		}
		draw_mesh(vm, m, Mat4(1), a[2], c, sway, fade)
		return {}
	})
	loki.vm_bind(vm, "g3d.wind", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		d := linalg.normalize0([2]f32{num(a[0]), num(a[1])})
		g3d.wind = {d.x, max(num(a[2]), 0), d.y, num(a[3])}
		return {}
	}, thread_safe = false)
	loki.vm_bind(vm, "g3d.press", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if a[0].i < 0 || a[0].i > 7 {
			loki.vm_raise(vm, "g3d.press: there are 8 of them, 0 to 7")
			return {}
		}
		g3d.press[a[0].i] = {num(a[1]), num(a[2]), num(a[3]), max(num(a[4]), 0)}
		return {}
	}, thread_safe = false)
	bind_main(vm, "g3d.line", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !in_g3d(vm) do return {}
		c := colour4(a[6], a[7], a[8], 1)
		add_line({num(a[0]), num(a[1]), num(a[2])}, {num(a[3]), num(a[4]), num(a[5])}, c)
		return {}
	})
	bind_main(vm, "g3d.grid", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !in_g3d(vm) do return {}
		size := num(a[0])
		cells := int(clamp(a[1].i, 1, 1000))
		c := colour4(a[2], a[3], a[4], 1)
		half := size / 2
		for i in 0 ..= cells {
			p := -half + size * f32(i) / f32(cells)
			add_line({p, 0, -half}, {p, 0, half}, c)
			add_line({-half, 0, p}, {half, 0, p}, c)
		}
		return {}
	})
	bind_main(vm, "g3d.end", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !in_g3d(vm) do return {}
		end_pass() // draws the lines (g3d_flush) and submits
		return {}
	})
	bind_main(vm, "g3d.view_projection", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		vp, ok := target_viewproj(vm, a[0], a[1])
		if !ok do return {}
		return matrix_slice(vm, vp)
	})
	loki.vm_bind(vm, "g3d.model_matrix", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return matrix_slice(vm, transform_matrix(a[0]))
	})
	bind_main(vm, "g3d.mvp", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		vp, ok := target_viewproj(vm, a[0], a[1])
		if !ok do return {}
		return matrix_slice(vm, vp * transform_matrix(a[2]))
	})
	bind_main(vm, "g3d.project", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		id := handle_id(a[1])
		if no_gpu(vm) || !target_valid(vm, id) do return {}
		t := &gpu.targets[id - 1]
		w, h := f32(t.w), f32(t.h)
		view, proj, _ := camera_matrices(a[0], w / max(h, 1))
		clip := proj * view * [4]f32{num(a[2]), num(a[3]), num(a[4]), 1}
		if clip.w <= 0 do return new_float_slice(vm, {-1, -1})
		ndc := clip.xy / clip.w
		return new_float_slice(vm, {(ndc.x * 0.5 + 0.5) * w, (0.5 - ndc.y * 0.5) * h})
	})
}

// --- lifetime -----------------------------------------------------------------------------------

// The built-in shaders and pipelines, made the first time they're needed.
@(private)
g3d_ensure :: proc(vm: ^loki.VM) -> bool {
	if g3d.ready do return true
	if no_gpu(vm) do return false
	g3d.vert = make_shader(MESH_VERT, .VERTEX, 0, 1)
	g3d.frag = make_shader(MESH_FRAG, .FRAGMENT, 1, 2)
	if g3d.vert == nil || g3d.frag == nil {
		loki.vm_raise(vm, "g3d: built-in shaders: %s", string(SDL.GetError()))
		return false
	}
	kind := proc(prim: SDL.GPUPrimitiveType, cull: SDL.GPUCullMode, blend: int, depth_write, wire: bool) -> Pipeline_Kind {
		attrs := make([]SDL.GPUVertexElementFormat, 4, runtime.heap_allocator())
		attrs[0], attrs[1], attrs[2], attrs[3] = .FLOAT3, .FLOAT3, .FLOAT2, .FLOAT4
		return Pipeline_Kind{
			vertex = g3d.vert, fragment = g3d.frag, attributes = attrs,
			primitive = prim, cull = cull, depth_test = true, depth_write = depth_write,
			blend = blend, wireframe = wire,
		}
	}
	g3d.solid = add_pipeline(kind(.TRIANGLELIST, .BACK, 0, true, false))
	g3d.alpha = add_pipeline(kind(.TRIANGLELIST, .BACK, 1, false, false))
	g3d.wire  = add_pipeline(kind(.TRIANGLELIST, .NONE, 0, true, true))
	g3d.lines = add_pipeline(kind(.LINELIST, .NONE, 0, true, false))
	g3d.ready = true
	return true
}

// Called before the GPU objects are released (gpu_on_close).
@(private)
g3d_release :: proc() {
	if g3d.vert != nil do SDL.ReleaseGPUShader(state.gpu, g3d.vert)
	if g3d.frag != nil do SDL.ReleaseGPUShader(state.gpu, g3d.frag)
	for s in ([]^SDL.GPUShader{g3d.copies_vert, g3d.water_vert, g3d.water_frag, g3d.surface, g3d.screen, g3d.sky_frag, g3d.heavens_frag}) do if s != nil do SDL.ReleaseGPUShader(state.gpu, s)
	delete(g3d.meshes)
	delete(g3d.copies)
	delete(g3d.copied)
	delete(g3d.line_data)
	delete(g3d.held)
	delete(g3d.boards)
	g3d = {} // pipelines and buffers live in gpu.*, released next
}

// --- passes -----------------------------------------------------------------------------------------

@(private)
g3d_begin :: proc(vm: ^loki.VM, target, camera: loki.Value, clear: bool, sky: SDL.FColor) {
	if !g3d_ensure(vm) do return
	if camera.kind != .Struct {
		loki.vm_raise(vm, "g3d.begin: the camera is null")
		return
	}
	id := handle_id(target)
	if !begin_pass(vm, id, clear, sky) do return
	refresh_target_handle(vm, target, id)
	if clear do g3d.sky_color = {sky.r, sky.g, sky.b, 1}
	g3d_open(camera_matrices(camera, pass_aspect()))
}

// The pass is open: what it looks through, and the lights it begins with.
@(private)
g3d_open :: proc(view, proj: Mat4, eye: Vec3) {
	g3d.view, g3d.proj = view, proj
	g3d.viewproj = proj * view
	g3d.eye = eye
	g3d.watcher = eye
	g3d.coat, g3d.wet = {}, {}
	g3d.around = nil
	g3d.casting, g3d.cuts, g3d.shadow = false, false, 0
	g3d.to_world = directions(view, proj)
	g3d.scene = Scene_UBO{
		light_dir   = {-0.4, -1, -0.3, 0},
		light_color = {1, 1, 1, 0},
		ambient     = {0.3, 0.3, 0.33, 0},
		camera_pos  = {eye.x, eye.y, eye.z, 1},
	}
	d := linalg.normalize0(g3d.scene.light_dir.xyz)
	g3d.scene.light_dir = {d.x, d.y, d.z, 0}
	g3d_lost()
	clear_dynamic_array(&g3d.line_data)
	clear_dynamic_array(&g3d.held)
	g3d.sorting = false
	g3d.active = true
}

// From a place on the screen to the direction in the world that is seen there.
@(private)
directions :: proc(view, proj: Mat4) -> Mat4 {
	turned := view
	turned[0, 3], turned[1, 3], turned[2, 3] = 0, 0, 0
	return linalg.inverse(proj * turned)
}

// Turns the open pass into the view from below a flat mirror. The picture is
// also the other way round from left to right: like that triangles keep their
// fronts, and the same pipelines work. shaders/surface.frag turns it back.
@(private)
g3d_mirror :: proc(height: f32) {
	under := Mat4{1, 0, 0, 0,  0, -1, 0, 2 * height,  0, 0, 1, 0,  0, 0, 0, 1}
	view := g3d.view * under
	proj := Mat4{-1, 0, 0, 0,  0, 1, 0, 0,  0, 0, 1, 0,  0, 0, 0, 1} * g3d.proj
	g3d.to_world = directions(view, proj)
	if g3d.eye.y > height {
		// the near plane becomes the mirror, which cuts off what is below it (E. Lengyel)
		inverse := linalg.inverse(view)
		plane := [4]f32{0, 1, 0, -height} * inverse // in the space of the camera
		corner := linalg.inverse(proj) * [4]f32{math.sign(plane.x) * math.sign(proj[0, 0]), math.sign(plane.y), 1, 1}
		if d := linalg.dot(plane, corner); d > 1e-6 {
			w := proj[3, 0] * corner.x + proj[3, 1] * corner.y + proj[3, 2] * corner.z + proj[3, 3] * corner.w
			row := plane * (w / d)
			proj[2, 0], proj[2, 1], proj[2, 2], proj[2, 3] = row.x, row.y, row.z, row.w
			g3d.cuts = true
		}
	}
	g3d.view, g3d.proj = view, proj
	g3d.viewproj = proj * view
	g3d.eye.y = 2 * height - g3d.eye.y
	g3d.scene.camera_pos.y = g3d.eye.y
	g3d.scene_dirty = true
}

@(private)
draw_sky :: proc(vm: ^loki.VM) {
	if g3d.sky == 0 {
		if g3d.screen == nil do g3d.screen = make_shader(SCREEN_VERT, .VERTEX, 0, 0)
		if g3d.sky_frag == nil do g3d.sky_frag = make_shader(SKY_FRAG, .FRAGMENT, 1, 1)
		if g3d.screen == nil || g3d.sky_frag == nil {
			loki.vm_raise(vm, "g3d: built-in shaders: %s", string(SDL.GetError()))
			return
		}
		g3d.sky = add_pipeline(Pipeline_Kind{vertex = g3d.screen, fragment = g3d.sky_frag, depth_test = true})
	}
	p := pipeline_variant(g3d.sky, pass_samples())
	if p == nil {
		loki.vm_raise(vm, "g3d: %s", string(SDL.GetError()))
		return
	}
	SDL.BindGPUGraphicsPipeline(gpu.pass, p)
	u := Sky_UBO{to_world = g3d.to_world, strength = {g3d.around_strength, 0, 0, 0}}
	SDL.PushGPUFragmentUniformData(gpu.cmd, 0, &u, size_of(Sky_UBO))
	bind_fragment_texture(0, g3d.around, true)
	SDL.DrawGPUPrimitives(gpu.pass, 3, 1, 0, 0)
	g3d_lost()
}

@(private)
heavens_pipeline :: proc(vm: ^loki.VM, samples: SDL.GPUSampleCount) -> ^SDL.GPUGraphicsPipeline {
	if g3d.heavens == 0 {
		if !shader_once(&g3d.screen, SCREEN_VERT, .VERTEX, 0, 0) || !shader_once(&g3d.heavens_frag, HEAVENS_FRAG, .FRAGMENT, 0, 1) {
			loki.vm_raise(vm, "g3d: built-in shaders: %s", string(SDL.GetError()))
			return nil
		}
		g3d.heavens = add_pipeline(Pipeline_Kind{vertex = g3d.screen, fragment = g3d.heavens_frag, depth_test = true})
	}
	p := pipeline_variant(g3d.heavens, samples)
	if p == nil do loki.vm_raise(vm, "g3d: %s", string(SDL.GetError()))
	return p
}

@(private)
heavens_of :: proc(s: loki.Value, time: f32) -> (u: Heavens_UBO) {
	// where something is that shines this way
	from :: proc(s: loki.Value, x, y, z: string) -> [4]f32 {
		d := linalg.normalize0(Vec3{-field_f(s, x), -field_f(s, y), -field_f(s, z)})
		return {d.x, d.y, d.z, 0}
	}
	u.mode = {0, time, 0, 0}
	u.zenith, u.horizon, u.ground = colour_of(field_i(s, "zenith")), colour_of(field_i(s, "horizon")), colour_of(field_i(s, "ground"))
	u.zenith.w = 1 / clamp(or(field_f(s, "haze"), 0.5), 0.05, 1)
	u.sun_at = from(s, "sun_dx", "sun_dy", "sun_dz")
	u.sun_at.w = math.to_radians(max(field_f(s, "sun_size"), 0))
	u.sun, u.glow = colour_of(field_i(s, "sun")), colour_of(field_i(s, "glow"))
	u.sun.w, u.glow.w = clamp(field_f(s, "stripes"), 0, 1), max(field_f(s, "sun_glow"), 0)
	u.moon_at = from(s, "moon_dx", "moon_dy", "moon_dz")
	u.moon_at.w = math.to_radians(max(field_f(s, "moon_size"), 0))
	u.moon = colour_of(field_i(s, "moon"))
	u.moon.w = field_f(s, "moon_phase")
	u.stars = {max(field_f(s, "stars"), 0), max(field_f(s, "nebula"), 0), field_f(s, "cloud_x"), field_f(s, "cloud_z")}
	u.nebula, u.cloud, u.shade = colour_of(field_i(s, "nebula_color")), colour_of(field_i(s, "cloud")), colour_of(field_i(s, "cloud_shade"))
	u.cloud.w, u.shade.w = clamp(field_f(s, "clouds"), 0, 1), max(or(field_f(s, "cloud_size"), 1), 0.05)
	u.flash = -from(s, "flash_x", "flash_y", "flash_z")
	u.flash.w = max(field_f(s, "flash"), 0)
	return
}

@(private)
paint_heavens :: proc(vm: ^loki.VM, t: ^Target_Data, sky: Heavens_UBO) -> bool {
	u := sky
	u.mode.x = 1
	p := heavens_pipeline(vm, t.samples)
	if p == nil do return false
	cmd := SDL.AcquireGPUCommandBuffer(state.gpu)
	if cmd == nil do return false
	ct := SDL.GPUColorTargetInfo{texture = t.color, load_op = .DONT_CARE, store_op = .STORE}
	if t.msaa != nil do ct.texture, ct.resolve_texture, ct.store_op = t.msaa, t.color, .RESOLVE
	dt := SDL.GPUDepthStencilTargetInfo{texture = t.depth, clear_depth = 1, load_op = .CLEAR, store_op = .DONT_CARE, stencil_load_op = .DONT_CARE, stencil_store_op = .DONT_CARE}
	pass := SDL.BeginGPURenderPass(cmd, &ct, 1, &dt)
	if pass != nil {
		SDL.BindGPUGraphicsPipeline(pass, p)
		SDL.PushGPUFragmentUniformData(cmd, 0, &u, size_of(u))
		SDL.DrawGPUPrimitives(pass, 3, 1, 0, 0)
		SDL.EndGPURenderPass(pass)
	}
	return SDL.SubmitGPUCommandBuffer(cmd) && pass != nil
}

// The number of a target made by shadow_target, or 0 and an error.
@(private)
shadow_target_id :: proc(vm: ^loki.VM, v: loki.Value) -> int {
	id := handle_id(v)
	if no_gpu(vm) || !target_valid(vm, id) do return 0
	if !gpu.targets[id - 1].shadow {
		loki.vm_raise(vm, "g3d: shadows need a target made by g3d.shadow_target()")
		return 0
	}
	return id
}

@(private)
in_g3d :: proc(vm: ^loki.VM) -> bool {
	if !g3d.active || gpu.pass == nil {
		loki.vm_raise(vm, "no 3D pass: call g3d.begin() first")
		return false
	}
	return true
}

@(private)
push_scene :: proc() {
	if !g3d.scene_dirty do return
	SDL.PushGPUFragmentUniformData(gpu.cmd, 0, &g3d.scene, size_of(Scene_UBO))
	g3d.scene_dirty = false
}

@(private)
draw_mesh :: proc(vm: ^loki.VM, m: ^Mesh_Data, model: Mat4, mat: loki.Value, copies: ^Copies_Data = nil, sway: f32 = 0, fade: f32 = 0, board: ^Board = nil) {
	if copies == nil && !in_picture(g3d.viewproj * model, m.middle, m.half) {
		g3d.skipped += 1
		return
	}
	color := [4]f32{1, 1, 1, 1}
	params := [4]f32{0, 0.3, 32, 0}
	tex := gpu.white
	smooth := true
	clamped := false
	wire := false
	surface: Surface
	if mat.kind == .Struct {
		a := int(loki.as_int(mat_v(mat, .a)))
		color = {
			f32(clamp(int(loki.as_int(mat_v(mat, .r))), 0, 255)) / 255,
			f32(clamp(int(loki.as_int(mat_v(mat, .g))), 0, 255)) / 255,
			f32(clamp(int(loki.as_int(mat_v(mat, .b))), 0, 255)) / 255,
			f32(clamp(a, 0, 255)) / 255 if a != 0 else 1,
		}
		shininess := mat_f(mat, .shininess)
		params = {1 if loki.as_bool(mat_v(mat, .unlit)) else 0, mat_f(mat, .specular), shininess if shininess > 0 else 32, clamp(mat_f(mat, .cut), 0, 1)}
		smooth = loki.as_bool(mat_v(mat, .smooth))
		wire = loki.as_bool(mat_v(mat, .wireframe))
		if t := mat_v(mat, .texture); t.kind == .Struct {
			tex = gpu_texture_of(vm, t)
			clamped = gpu.clamped[handle_id(t)]
			if tex == nil do return
		}
		ok := true
		if !g3d.casting do surface, ok = surface_of(vm, mat, color, tex, params.x > 0)
		if !ok do return
	} else if g3d.shadow != 0 || g3d.coat.a > 0 || g3d.wet.x > 0 {
		surface, _ = surface_of(vm, mat, color, tex, false)
	}
	blends := !wire && (color.a < 1 || (mat.kind == .Struct && loki.as_bool(mat_v(mat, .blend))))
	if g3d.casting && (blends || wire) do return
	d := Drawing{
		vbuf = m.vbuf, ibuf = m.ibuf, indices = m.indices, count = 1,
		place = model, model = model, color = color, params = params,
		tex = tex, around = g3d.around, smooth = smooth, clamped = clamped, surface = surface, shadow = g3d.shadow,
	}
	if surface.used {
		if !surface_ensure(vm) do return
		d.pipeline = g3d.surface_wire if wire else g3d.surface_alpha if blends else g3d.surface_solid
	} else {
		d.pipeline = g3d.wire if wire else g3d.alpha if blends else g3d.solid
	}
	middle := m.middle
	if copies != nil {
		d.pipeline = copies_pipeline(vm, d.pipeline)
		if d.pipeline == 0 do return
		d.copies, d.count = copies.buf, copies.count
		d.copies_u = Copies_UBO{view_projection = g3d.viewproj, wind = g3d.wind, press = g3d.press}
		d.copies_u.eye = {g3d.watcher.x, g3d.watcher.y, g3d.watcher.z, fade}
		d.copies_u.look = {sway, 1 / max(m.top, 0.0001), 0, 0}
		middle = (copies.low + copies.high) / 2
	} else if board == nil {
		d.normal = normal_matrix(model)
	} else {
		d.normal, d.model = board.normal, board.lit
	}
	if g3d.sorting && blends {
		d.depth = -(g3d.view * d.place * [4]f32{middle.x, middle.y, middle.z, 1}).z
		append(&g3d.held, d)
		return
	}
	if !submit_drawing(&d) do loki.vm_raise(vm, "g3d: %s", string(SDL.GetError()))
}

@(private)
submit_drawing :: proc(d: ^Drawing) -> bool {
	p := pipeline_variant(d.pipeline, pass_samples())
	if p == nil do return false
	mu := Material_UBO{color = d.color, params = d.params}
	same := g3d.bound.pipeline == p
	if !same {
		SDL.BindGPUGraphicsPipeline(gpu.pass, p)
		g3d.bound = {pipeline = p}
		g3d.scene_dirty = true
	}

	if d.copies != 0 {
		SDL.PushGPUVertexUniformData(gpu.cmd, 0, &d.copies_u, size_of(Copies_UBO))
	} else {
		obj := Object_UBO{mvp = g3d.viewproj * d.place, model = d.model, normal = d.normal}
		SDL.PushGPUVertexUniformData(gpu.cmd, 0, &obj, size_of(Object_UBO))
	}
	push_scene()
	if !same || g3d.bound.material != mu {
		SDL.PushGPUFragmentUniformData(gpu.cmd, 1, &mu, size_of(Material_UBO))
		g3d.bound.material = mu
	}
	bind_fragment_texture(0, d.tex, d.smooth, d.clamped)
	if d.surface.used {
		if !g3d.bound.surfaced || g3d.bound.surface != d.surface.data {
			SDL.PushGPUFragmentUniformData(gpu.cmd, 2, &d.surface.data, size_of(Surface_UBO))
			g3d.bound.surface, g3d.bound.surfaced = d.surface.data, true
		}
		bind_fragment_texture(1, d.surface.normal, d.smooth, d.surface.normal_clamped)
		bind_fragment_texture(2, d.surface.glow, d.smooth, d.surface.glow_clamped)
		bind_fragment_texture(3, d.around if d.around != nil else gpu.white, true)
		bind_fragment_texture(4, d.surface.mirror, true, true)
		bind_fragment_texture(5, gpu.targets[d.shadow - 1].depth if d.surface.shadow else gpu.white, false, true)
		bind_fragment_texture(6, d.surface.orm, d.smooth, d.surface.orm_clamped)
		bind_fragment_texture(7, d.surface.ao, d.smooth, d.surface.ao_clamped)
		bind_fragment_texture(8, d.surface.height, d.smooth, d.surface.height_clamped)
		bind_fragment_texture(9, d.surface.emissive, d.smooth, d.surface.emissive_clamped)
	}

	bind_vertex_buffer(gpu.buffers[d.vbuf - 1].buf)
	ib := SDL.GPUBufferBinding{buffer = gpu.buffers[d.ibuf - 1].buf}
	SDL.BindGPUIndexBuffer(gpu.pass, ib, ._32BIT)
	if d.copies != 0 {
		places := SDL.GPUBufferBinding{buffer = gpu.buffers[d.copies - 1].buf}
		SDL.BindGPUVertexBuffers(gpu.pass, 1, &places, 1)
	}
	SDL.DrawGPUIndexedPrimitives(gpu.pass, d.indices, d.count, 0, 0, 0)
	g3d.drawn += 1
	g3d.triangles += int(d.indices / 3) * int(d.count)
	return true
}

// Something else drew in this pass, with a pipeline and uniforms of its own.
@(private)
g3d_lost :: proc() {
	g3d.bound = {}
	g3d.scene_dirty = true
}

// The see-through things that wait, from far to near. Also before anything of theirs is freed.
@(private)
draw_held :: proc() {
	if len(g3d.held) == 0 do return
	order := make([]int, len(g3d.held), context.temp_allocator)
	for &o, i in order do o = i
	// those that are as far away stay in the order in which they came
	slice.stable_sort_by(order, proc(a, b: int) -> bool { return g3d.held[a].depth > g3d.held[b].depth })
	if gpu.pass != nil do for o in order do submit_drawing(&g3d.held[o])
	clear_dynamic_array(&g3d.held)
}

// How a board differs from a mesh: its normals, and where the light finds it.
@(private)
Board :: struct {
	normal, lit: Mat4,
}

// The front and the right-hand side of a board at this place.
@(private)
board_axes :: proc(at: Vec3, round: bool) -> (right, up, front: Vec3) {
	// the axes of the camera, which are the rows of the view
	across := Vec3{g3d.view[0, 0], g3d.view[0, 1], g3d.view[0, 2]}
	over := Vec3{g3d.view[1, 0], g3d.view[1, 1], g3d.view[1, 2]}
	back := Vec3{g3d.view[2, 0], g3d.view[2, 1], g3d.view[2, 2]}
	flat := g3d.proj[3, 3] == 1 // no perspective: everything is seen from the same side
	front = back if flat else linalg.normalize0(g3d.eye - at)
	if round {
		if front == {} do front = back
		right = linalg.normalize0(linalg.cross(over, front))
		return right, linalg.cross(front, right), front
	}
	up = {0, 1, 0}
	front = linalg.normalize0(Vec3{front.x, 0, front.z})
	if front == {} do front = linalg.normalize0(linalg.cross(Vec3{across.x, 0, across.z}, up)) // seen from right above
	if front == {} do front = {0, 0, 1}
	return linalg.cross(up, front), up, front
}

@(private)
draw_board :: proc(vm: ^loki.VM, b, mat: loki.Value) {
	tw, th := 1, 1
	if mat.kind == .Struct {
		if t := field(mat, "texture"); t.kind == .Struct do tw, th = max(field_i(t, "w"), 1), max(field_i(t, "h"), 1)
	}
	sx, sy, sw, sh := field_i(b, "sx"), field_i(b, "sy"), field_i(b, "sw"), field_i(b, "sh")
	if sw <= 0 do sw = tw - sx
	if sh <= 0 do sh = th - sy
	if sw <= 0 || sh <= 0 do return
	w, h := field_f(b, "w"), field_f(b, "h")
	shape := f32(sw) / f32(sh)
	if w <= 0 && h <= 0 do h = 1
	if w <= 0 do w = h * shape
	if h <= 0 do h = w / shape

	round := field_b(b, "round")
	key := [7]int{tw, th, sx, sy, sw, sh, (1 if round else 0) + (2 if mat.kind == .Struct && field_b(mat, "smooth") else 0)}
	id, known := g3d.boards[key]
	if !known {
		if len(g3d.boards) >= 4096 { // parts that slide over a picture, probably
			draw_held()
			for _, old in g3d.boards do free_mesh(&g3d.meshes[old - 1])
			clear(&g3d.boards)
		}
		id = add_mesh(make_board(key))
		g3d.boards[key] = id
	}
	at := Vec3{field_f(b, "x"), field_f(b, "y"), field_f(b, "z")}
	right, up, front := board_axes(at, round)
	if spin := math.to_radians(field_f(b, "spin")); round && spin != 0 {
		c, s := math.cos(spin), math.sin(spin)
		right, up = right * c - up * s, right * s + up * c
	}
	turned := Mat4{
		right.x, up.x, front.x, 0,
		right.y, up.y, front.y, 0,
		right.z, up.z, front.z, 0,
		0, 0, 0, 1,
	}
	model := turned * Mat4{w, 0, 0, 0,  0, h, 0, 0,  0, 0, 1, 0,  0, 0, 0, 1}
	model[0, 3], model[1, 3], model[2, 3] = at.x, at.y, at.z
	how := Board{normal = turned, lit = model}
	// Seen from the sun it stands another way than seen from here, so half of it would be in its own
	// shadow. The light finds it as far towards the sun as it is wide.
	if g3d.shadow != 0 {
		sun := g3d.scene.light_dir.xyz
		off := sun * -(w * 0.6 / max(math.sqrt(sun.x * sun.x + sun.z * sun.z), 0.3))
		how.lit[0, 3] += off.x
		how.lit[1, 3] += off.y
		how.lit[2, 3] += off.z
	}
	if field_b(b, "flip") {
		// the picture is turned round, and so is the order of its corners
		id = flipped_board(key, id)
	}
	draw_mesh(vm, &g3d.meshes[id - 1], model, mat, board = &how)
}

@(private)
flipped_board :: proc(key: [7]int, plain: int) -> int {
	k := key
	k[6] += 4
	if id, ok := g3d.boards[k]; ok do return id
	id := add_mesh(make_board(k))
	g3d.boards[k] = id
	return id
}

// One unit wide and high. Its normals lean to the sides, so that it is lit like a post, or a ball.
@(private)
make_board :: proc(key: [7]int) -> Builder {
	b := builder()
	round, smooth, flip := key[6] & 1 != 0, key[6] & 2 != 0, key[6] & 4 != 0
	inside := f32(0.5) if smooth else 0.02 // of a pixel, or its neighbours in the picture would show
	u0, v0 := (f32(key[2]) + inside) / f32(key[0]), (f32(key[3]) + inside) / f32(key[1])
	u1, v1 := (f32(key[2] + key[4]) - inside) / f32(key[0]), (f32(key[3] + key[5]) - inside) / f32(key[1])
	if flip do u0, u1 = u1, u0
	low := f32(-0.5) if round else 0
	lean := [2]f32{-0.4, 0.4} if round else [2]f32{0.15, 0.45}
	i: [4]u32
	for k in 0 ..< 4 {
		x, y := f32(k & 1), f32(k >> 1)
		n := linalg.normalize(Vec3{(x - 0.5) * 1.3, lean[k >> 1], 0.75})
		i[k] = vertex(&b, {x - 0.5, low + y, 0}, n, u1 if k & 1 != 0 else u0, v0 if k >> 1 != 0 else v1)
	}
	triangle(&b, i[0], i[1], i[3], {0, 0, 1})
	triangle(&b, i[0], i[3], i[2], {0, 0, 1})
	return b
}

// 0xRRGGBB
@(private)
colour_of :: proc(rgb: int) -> [4]f32 {
	return {f32(rgb >> 16 & 255) / 255, f32(rgb >> 8 & 255) / 255, f32(rgb & 255) / 255, 1}
}

@(private)
draw_water :: proc(vm: ^loki.VM, m: ^Mesh_Data, model: Mat4, w: loki.Value, time: f32) {
	mirror := field(w, "mirror")
	if mirror.kind == .Struct && gpu.targets[gpu.pass_target - 1].texture_id == handle_id(mirror) do return // the mirror, in its own picture
	if g3d.water == 0 {
		if !shader_once(&g3d.water_vert, WATER_VERT, .VERTEX, 0, 1) || !shader_once(&g3d.water_frag, WATER_FRAG, .FRAGMENT, 3, 2) {
			loki.vm_raise(vm, "g3d: built-in shaders: %s", string(SDL.GetError()))
			return
		}
		attrs := make([]SDL.GPUVertexElementFormat, 4, runtime.heap_allocator())
		attrs[0], attrs[1], attrs[2], attrs[3] = .FLOAT3, .FLOAT3, .FLOAT2, .FLOAT4
		// it hides what of itself is behind a wave, so it writes how far away it is
		g3d.water = add_pipeline(Pipeline_Kind{
			vertex = g3d.water_vert, fragment = g3d.water_frag, attributes = attrs,
			primitive = .TRIANGLELIST, cull = .NONE, depth_test = true, depth_write = true, blend = 1,
		})
	}
	high := max(field_f(w, "waves"), 0)
	if !in_picture(g3d.viewproj * model, m.middle, m.half, high / max(min(linalg.length(model[0].xyz), linalg.length(model[1].xyz), linalg.length(model[2].xyz)), 0.0001)) {
		g3d.skipped += 1
		return
	}
	p := pipeline_variant(g3d.water, pass_samples())
	if p == nil {
		loki.vm_raise(vm, "g3d: %s", string(SDL.GetError()))
		return
	}
	SDL.BindGPUGraphicsPipeline(gpu.pass, p)
	to := linalg.normalize0([2]f32{field_f(w, "to_x"), field_f(w, "to_z")})
	if to == {} do to = {1, 0}
	waves := [4]f32{high, or(field_f(w, "length"), 8), time, max(field_f(w, "depth"), 0)}
	way := [4]f32{to.x, to.y, or(field_f(w, "speed"), 1), max(field_f(w, "ripples"), 0)}
	v := Waves_UBO{view_projection = g3d.viewproj, model = model, waves = waves, way = way}
	SDL.PushGPUVertexUniformData(gpu.cmd, 0, &v, size_of(Waves_UBO))

	u := Water_UBO{waves = waves, way = way, sky = g3d.sky_color, ground = g3d.scene.ambient * 0.5, rings = g3d.rings}
	u.deep, u.shallow = colour_of(field_i(w, "deep")), colour_of(field_i(w, "shallow"))
	u.deep.w, u.shallow.w = or(field_f(w, "clear"), 3), max(field_f(w, "foam"), 0)
	u.sky.w = g3d.around_strength if g3d.around != nil else 0
	u.mirror.y = clamp(field_f(w, "reflect"), 0, 1)
	seen := gpu.white
	if mirror.kind == .Struct {
		seen = gpu_texture_of(vm, mirror)
		if seen == nil do return
		t := &gpu.targets[gpu.pass_target - 1]
		u.mirror = {1, u.mirror.y, 1 / f32(t.w), 1 / f32(t.h)}
	}
	dark := gpu.white
	if g3d.shadow != 0 && gpu.targets[g3d.shadow - 1].shadow {
		t := &gpu.targets[g3d.shadow - 1]
		u.sun = t.sun
		u.shadow = {g3d.shadow_strength, max(g3d.shadow_soft / t.sun_across * 0.5, 1.2 / f32(t.w)), 0, 0}
		dark = t.depth
	}
	g3d.scene_dirty = true
	push_scene()
	SDL.PushGPUFragmentUniformData(gpu.cmd, 1, &u, size_of(Water_UBO))
	bind_fragment_texture(0, g3d.around if g3d.around != nil else gpu.white, true)
	bind_fragment_texture(1, seen, true, true)
	bind_fragment_texture(2, dark, false, true)
	bind_vertex_buffer(gpu.buffers[m.vbuf - 1].buf)
	ib := SDL.GPUBufferBinding{buffer = gpu.buffers[m.ibuf - 1].buf}
	SDL.BindGPUIndexBuffer(gpu.pass, ib, ._32BIT)
	SDL.DrawGPUIndexedPrimitives(gpu.pass, m.indices, 1, 0, 0, 0)
	g3d.drawn += 1
	g3d.triangles += int(m.indices / 3)
	g3d_lost()
}

// The same pipeline, with shaders/copies.vert and a buffer of places.
@(private)
copies_pipeline :: proc(vm: ^loki.VM, plain: int) -> int {
	for pair in g3d.copied do if pair[0] == plain do return pair[1]
	if g3d.copies_vert == nil {
		g3d.copies_vert = make_shader(COPIES_VERT, .VERTEX, 0, 1)
		if g3d.copies_vert == nil {
			loki.vm_raise(vm, "g3d: built-in shaders: %s", string(SDL.GetError()))
			return 0
		}
	}
	k := gpu.pipelines[plain - 1].kind
	k.vertex = g3d.copies_vert
	k.instanced = 2
	attrs := make([]SDL.GPUVertexElementFormat, len(k.attributes) + 2, runtime.heap_allocator())
	copy(attrs, k.attributes)
	attrs[len(attrs) - 2], attrs[len(attrs) - 1] = .FLOAT4, .FLOAT4
	k.attributes = attrs
	id := add_pipeline(k)
	append(&g3d.copied, [2]int{plain, id})
	return id
}

// Can any of them be in the picture?
@(private)
copies_seen :: proc(m: ^Mesh_Data, c: ^Copies_Data, fade: f32) -> bool {
	middle, half := (c.low + c.high) / 2, (c.high - c.low) / 2
	reach := m.reach * c.size
	if fade > 0 && linalg.length(middle - g3d.watcher) - linalg.length(half) - reach > fade do return false
	return in_picture(g3d.viewproj, middle, half, reach)
}

// Can a box be in the picture, or, in a pass of begin_shadow, throw a shadow into it? `to_clip`: from where
// the box is to clip space. `more`: so much larger is it on all sides. What is nearer than the near plane or
// beyond the far one counts too, as both are drawn; only a mirror cuts off what is in front of it.
@(private)
in_picture :: proc(to_clip: Mat4, middle, half: Vec3, more: f32 = 0) -> bool {
	outside :: proc(side: [4]f32, middle, half: Vec3, more: f32) -> bool {
		reach := abs(side.x) * half.x + abs(side.y) * half.y + abs(side.z) * half.z
		if more > 0 do reach += linalg.length(side.xyz) * more
		away := side.x * middle.x + side.y * middle.y + side.z * middle.z + side.w
		return away + reach < 0
	}
	m := to_clip
	last := [4]f32{m[3, 0], m[3, 1], m[3, 2], m[3, 3]}
	if outside(last, middle, half, more) do return false // behind the eye
	for i in 0 ..< 2 {
		row := [4]f32{m[i, 0], m[i, 1], m[i, 2], m[i, 3]}
		if outside(last + row, middle, half, more) || outside(last - row, middle, half, more) do return false
	}
	return !g3d.cuts || !outside({m[2, 0], m[2, 1], m[2, 2], m[2, 3]}, middle, half, more)
}

// Where the fields of a class of this module are, by name, looked up once: materials and transforms are read
// for every draw call. The members of E are the names of the fields.
@(private)
Reader :: struct($E: typeid) {
	type: ^loki.Type,
	at:   [E]int,
}
@(private)
Material_Field :: enum {
	r, g, b, a, unlit, texture, smooth, specular, shininess, wireframe,
	normal_map, bump, glow_map, glow, reflect, blur, mirror, slide_u, slide_v,
	cut, blend, bare, fade_from, fade_to, rim,
	pbr, roughness, metallic, ior, clearcoat, clearcoat_roughness,
	orm_map, ao_map, height_map, height_scale, emissive_map,
}
@(private)
Transform_Field :: enum { x, y, z, yaw, pitch, roll, scale, sx, sy, sz }

@(private)
read :: proc(r: ^Reader($E), v: loki.Value, f: E) -> loki.Value {
	if v.kind != .Struct do return {}
	o := (^loki.Struct_Obj)(v.obj)
	if o.type != r.type {
		for name in E do r.at[name] = loki.field_index(o.type, reflect.enum_string(name))
		r.type = o.type
	}
	at := r.at[f]
	return o.fields[at] if at >= 0 && at < len(o.fields) else {}
}
@(private)
mat_v :: proc(m: loki.Value, f: Material_Field) -> loki.Value { return read(&g3d.materials, m, f) }
@(private)
mat_f :: proc(m: loki.Value, f: Material_Field) -> f32 { return f32(loki.as_float(mat_v(m, f))) }

// The part of a material that needs shaders/surface.frag.
@(private)
Surface :: struct {
	used, shadow:         bool,
	data:                 Surface_UBO,
	normal, glow, mirror: ^SDL.GPUTexture,
	orm, ao, height, emissive: ^SDL.GPUTexture,
	normal_clamped, glow_clamped: bool,
	orm_clamped, ao_clamped, height_clamped, emissive_clamped: bool,
}

// Not ok: nothing is to be drawn.
@(private)
surface_of :: proc(vm: ^loki.VM, mat: loki.Value, color: [4]f32, base: ^SDL.GPUTexture, unlit: bool) -> (s: Surface, ok: bool) {
	normal, glow, mirror := mat_v(mat, .normal_map), mat_v(mat, .glow_map), mat_v(mat, .mirror)
	orm, ao, height, emissive := mat_v(mat, .orm_map), mat_v(mat, .ao_map), mat_v(mat, .height_map), mat_v(mat, .emissive_map)
	shine, reflects := mat_f(mat, .glow), clamp(mat_f(mat, .reflect), 0, 1)
	pbr := loki.as_bool(mat_v(mat, .pbr))
	roughness := mat_f(mat, .roughness)
	metallic := mat_f(mat, .metallic)
	ior := mat_f(mat, .ior)
	clearcoat := mat_f(mat, .clearcoat)
	clearcoat_roughness := mat_f(mat, .clearcoat_roughness)
	if mirror.kind == .Struct && gpu.targets[gpu.pass_target - 1].texture_id == handle_id(mirror) do return {}, false // the mirror, in its own picture
	s.shadow = g3d.shadow != 0 && !unlit && gpu.targets[g3d.shadow - 1].shadow // not if it was freed
	covered := 1 - clamp(mat_f(mat, .bare), 0, 1)
	if unlit do covered = 0
	coated, soaked := g3d.coat.a * covered, g3d.wet.x * covered
	s.used = pbr || normal.kind == .Struct || glow.kind == .Struct || shine > 0 || reflects > 0 || s.shadow || coated > 0 || soaked > 0 || mat_f(mat, .fade_to) > 0 || (mat_f(mat, .rim) > 0 && !unlit)
	if !s.used do return s, true

	s.normal, s.glow, s.mirror = gpu.white, base, gpu.white
	s.orm, s.ao, s.height, s.emissive = gpu.white, gpu.white, gpu.white, gpu.white
	if normal.kind == .Struct {
		s.normal = gpu_texture_of(vm, normal)
		s.normal_clamped = gpu.clamped[handle_id(normal)]
		bump := mat_f(mat, .bump)
		s.data.maps.x = bump if bump != 0 else 1
	}
	if glow.kind == .Struct {
		s.glow = gpu_texture_of(vm, glow)
		s.glow_clamped = gpu.clamped[handle_id(glow)]
		if shine <= 0 do shine = 1
		s.data.glow = {shine, shine, shine, 0}
	} else {
		s.data.glow = color * max(shine, 0)
		s.data.glow.w = 1
	}
	if orm.kind == .Struct {
		s.orm = gpu_texture_of(vm, orm)
		s.orm_clamped = gpu.clamped[handle_id(orm)]
	}
	if ao.kind == .Struct {
		s.ao = gpu_texture_of(vm, ao)
		s.ao_clamped = gpu.clamped[handle_id(ao)]
	}
	if height.kind == .Struct {
		s.height = gpu_texture_of(vm, height)
		s.height_clamped = gpu.clamped[handle_id(height)]
	}
	if emissive.kind == .Struct {
		s.emissive = gpu_texture_of(vm, emissive)
		s.emissive_clamped = gpu.clamped[handle_id(emissive)]
	}
	s.data.maps.y = reflects
	s.data.pbr = {
		1 if pbr else 0,
		roughness if roughness > 0 else 0.5,
		clamp(metallic, 0, 1),
		clamp(clearcoat, 0, 1),
	}
	s.data.height = {
		clamp(mat_f(mat, .height_scale), 0, 1),
		clearcoat_roughness if clearcoat_roughness > 0 else 0.08,
		ior if ior > 0 else 1.5,
		1 if height.kind == .Struct else 0,
	}
	s.data.emissive = {1 if emissive.kind == .Struct else 0, 0, 1 if orm.kind == .Struct else 0, 0}
	s.data.coat, s.data.coat_on = g3d.coat, g3d.coat_on
	s.data.coat.a = coated
	s.data.wet = {soaked, g3d.wet.y, g3d.wet.z, mat_f(mat, .fade_to)}
	s.data.maps.z = clamp(mat_f(mat, .blur), 0, 1)
	if mirror.kind == .Struct && reflects > 0 {
		s.mirror = gpu_texture_of(vm, mirror)
		t := &gpu.targets[gpu.pass_target - 1]
		s.data.mirror = {1, 0.04, 1 / f32(t.w), 1 / f32(t.h)}
	}
	if s.normal == nil || s.glow == nil || s.mirror == nil do return s, false

	u, v := mat_f(mat, .slide_u), mat_f(mat, .slide_v)
	s.data.slide = {u, v, 1 if u != 0 || v != 0 else 0, mat_f(mat, .fade_from)}
	s.data.sky = g3d.sky_color
	s.data.sky.w = g3d.around_strength if g3d.around != nil else 0
	s.data.ground = g3d.scene.ambient * 0.5
	s.data.ground.w = mat_f(mat, .rim)
	if s.shadow {
		t := &gpu.targets[g3d.shadow - 1]
		pixel := 1 / f32(t.w)
		s.data.sun = t.sun
		s.data.shadow = {g3d.shadow_strength, max(g3d.shadow_soft / t.sun_across * 0.5, pixel * 1.2), pixel, pixel * t.sun_across}
		s.data.sun_scale = {t.sun_across * t.sun_across / 4, t.sun_along * t.sun_along, 0, 0}
	}
	return s, true
}

// The texture is being freed, perhaps in the middle of a pass.
@(private)
g3d_forget :: proc(texture_id: int) {
	draw_held()
	if g3d.around_id == texture_id do g3d.around = nil
}

@(private)
surface_ensure :: proc(vm: ^loki.VM) -> bool {
	if g3d.surface != nil do return true
	g3d.surface = make_shader(SURFACE_FRAG, .FRAGMENT, 10, 3)
	if g3d.surface == nil {
		loki.vm_raise(vm, "g3d: built-in shaders: %s", string(SDL.GetError()))
		return false
	}
	of := proc(plain: int) -> int {
		k := gpu.pipelines[plain - 1].kind
		k.fragment = g3d.surface
		attrs := make([]SDL.GPUVertexElementFormat, len(k.attributes), runtime.heap_allocator())
		copy(attrs, k.attributes)
		k.attributes = attrs
		return add_pipeline(k)
	}
	g3d.surface_solid, g3d.surface_alpha, g3d.surface_wire = of(g3d.solid), of(g3d.alpha), of(g3d.wire)
	return true
}

@(private)
add_line :: proc(a, b: Vec3, c: [4]f32) {
	for p in ([2]Vec3{a, b}) {
		append(&g3d.line_data, p.x, p.y, p.z, 0, 1, 0, 0, 0, c.r, c.g, c.b, c.a)
	}
}

// End of a pass (from end_pass): draws the lines collected since begin.
@(private)
g3d_flush :: proc() {
	if !g3d.active do return
	g3d.active = false
	draw_lines()
	draw_held()
}

@(private)
draw_lines :: proc() {
	if len(g3d.line_data) == 0 || g3d.casting do return
	bytes := u32(len(g3d.line_data) * 4)
	if g3d.line_buffer == 0 {
		g3d.line_buffer = create_buffer({.VERTEX}, raw_data(g3d.line_data), bytes)
	} else {
		update_buffer(&gpu.buffers[g3d.line_buffer - 1], raw_data(g3d.line_data), bytes)
	}
	buf := gpu.buffers[g3d.line_buffer - 1].buf
	p := pipeline_variant(g3d.lines, pass_samples())
	if buf == nil || p == nil do return
	SDL.BindGPUGraphicsPipeline(gpu.pass, p)
	identity := Mat4(1)
	obj := Object_UBO{mvp = g3d.viewproj, model = identity, normal = identity}
	SDL.PushGPUVertexUniformData(gpu.cmd, 0, &obj, size_of(Object_UBO))
	g3d.scene_dirty = true
	push_scene()
	mu := Material_UBO{color = {1, 1, 1, 1}, params = {1, 0, 32, 0}} // unlit: vertex colour
	SDL.PushGPUFragmentUniformData(gpu.cmd, 1, &mu, size_of(Material_UBO))
	bind_fragment_texture(0, gpu.white, false)
	bind_vertex_buffer(buf)
	SDL.DrawGPUPrimitives(gpu.pass, u32(len(g3d.line_data) / FLOATS_PER_VERTEX), 1, 0, 0)
	g3d_lost()
}

// --- matrices ----------------------------------------------------------------------------------------
//
// Right-handed, y up, camera looking down -z. Clip-space depth is 0..1, as
// SDL_GPU uses on every backend. Matrices are column-major, as GLSL expects.

@(private)
camera_matrices :: proc(cam: loki.Value, aspect: f32) -> (view, proj: Mat4, eye: Vec3) {
	eye = {field_f(cam, "x"), field_f(cam, "y"), field_f(cam, "z")}
	target := Vec3{field_f(cam, "tx"), field_f(cam, "ty"), field_f(cam, "tz")}
	if eye == target do eye.z += 1
	view = look_at(eye, target)
	if roll := field_f(cam, "roll"); roll != 0 do view = rotation(0, 0, -math.to_radians(roll)) * view
	near := field_f(cam, "near")
	far := field_f(cam, "far")
	if near <= 0 do near = 0.1
	if far <= near do far = max(1000, near * 10)
	if field_b(cam, "ortho") {
		size := field_f(cam, "size")
		if size <= 0 do size = 10
		proj = orthographic(size, aspect, near, far)
	} else {
		fov := field_f(cam, "fov")
		if fov <= 0 do fov = 60
		proj = perspective(math.to_radians(clamp(fov, 1, 179)), aspect, near, far)
	}
	return
}

@(private)
look_at :: proc(eye, target: Vec3) -> Mat4 {
	f := linalg.normalize(target - eye)
	up := Vec3{0, 1, 0}
	if abs(linalg.dot(f, up)) > 0.999 do up = {0, 0, -1} // looking straight up or down
	s := linalg.normalize(linalg.cross(f, up))
	u := linalg.cross(s, f)
	return Mat4{
		 s.x,  s.y,  s.z, -linalg.dot(s, eye),
		 u.x,  u.y,  u.z, -linalg.dot(u, eye),
		-f.x, -f.y, -f.z,  linalg.dot(f, eye),
		   0,    0,    0,  1,
	}
}

@(private)
perspective :: proc(fovy, aspect, near, far: f32) -> Mat4 {
	f := 1 / math.tan(fovy / 2)
	return Mat4{
		f / aspect, 0, 0,                    0,
		0,          f, 0,                    0,
		0,          0, far / (near - far),   near * far / (near - far),
		0,          0, -1,                   0,
	}
}

@(private)
orthographic :: proc(height, aspect, near, far: f32) -> Mat4 {
	w := height * aspect
	return Mat4{
		2 / w, 0,          0,                 0,
		0,     2 / height, 0,                 0,
		0,     0,          1 / (near - far),  near / (near - far),
		0,     0,          0,                 1,
	}
}

@(private)
rotation :: proc(yaw, pitch, roll: f32) -> Mat4 {
	cy, sy := math.cos(yaw), math.sin(yaw)
	cp, sp := math.cos(pitch), math.sin(pitch)
	cr, sr := math.cos(roll), math.sin(roll)
	ry := Mat4{cy, 0, sy, 0,  0, 1, 0, 0,  -sy, 0, cy, 0,  0, 0, 0, 1}
	rx := Mat4{1, 0, 0, 0,  0, cp, -sp, 0,  0, sp, cp, 0,  0, 0, 0, 1}
	rz := Mat4{cr, -sr, 0, 0,  sr, cr, 0, 0,  0, 0, 1, 0,  0, 0, 0, 1}
	return ry * rx * rz
}

// The Transform angles, in degrees, that turn -z to `dir` and y towards `up`.
@(private)
angles_facing :: proc(dir, up: Vec3) -> (yaw, pitch, roll: f32) {
	d := linalg.normalize0(dir)
	if d == {} do return
	flat := math.sqrt(d.x * d.x + d.z * d.z)
	pitch = math.atan2(d.y, flat)
	if flat > 1e-6 {
		yaw = math.atan2(-d.x, -d.z)
	} else {
		// straight up or down: `up` alone says which way it is turned
		yaw = math.atan2(up.x * d.y, up.z * d.y)
	}
	r := rotation(yaw, pitch, 0)
	x := linalg.dot(up, Vec3{r[0, 0], r[1, 0], r[2, 0]})
	y := linalg.dot(up, Vec3{r[0, 1], r[1, 1], r[2, 1]})
	if abs(x) > 1e-6 || abs(y) > 1e-6 do roll = math.atan2(-x, y)
	return math.to_degrees(yaw), math.to_degrees(pitch), math.to_degrees(roll)
}

// Translation * rotation * scale; null means identity.
@(private)
transform_matrix :: proc(t: loki.Value) -> Mat4 {
	if t.kind != .Struct do return Mat4(1)
	s := num(read(&g3d.transforms, t, .scale))
	if s == 0 do s = 1
	scale := Vec3{num(read(&g3d.transforms, t, .sx)), num(read(&g3d.transforms, t, .sy)), num(read(&g3d.transforms, t, .sz))}
	for &c in scale {
		if c == 0 do c = s
	}
	r := rotation(math.to_radians(num(read(&g3d.transforms, t, .yaw))), math.to_radians(num(read(&g3d.transforms, t, .pitch))), math.to_radians(num(read(&g3d.transforms, t, .roll))))
	m := r * Mat4{scale.x, 0, 0, 0,  0, scale.y, 0, 0,  0, 0, scale.z, 0,  0, 0, 0, 1}
	m[0, 3] = num(read(&g3d.transforms, t, .x))
	m[1, 3] = num(read(&g3d.transforms, t, .y))
	m[2, 3] = num(read(&g3d.transforms, t, .z))
	return m
}

// The inverse-transpose of the upper 3x3, for normals under any scale.
@(private)
normal_matrix :: proc(m: Mat4) -> Mat4 {
	a := matrix[3, 3]f32{
		m[0, 0], m[0, 1], m[0, 2],
		m[1, 0], m[1, 1], m[1, 2],
		m[2, 0], m[2, 1], m[2, 2],
	}
	det := linalg.determinant(a)
	if abs(det) < 1e-12 do return Mat4(1)
	n := linalg.transpose(linalg.inverse(a))
	return Mat4{
		n[0, 0], n[0, 1], n[0, 2], 0,
		n[1, 0], n[1, 1], n[1, 2], 0,
		n[2, 0], n[2, 1], n[2, 2], 0,
		0,       0,       0,       1,
	}
}

@(private)
target_viewproj :: proc(vm: ^loki.VM, cam, target: loki.Value) -> (Mat4, bool) {
	id := handle_id(target)
	if no_gpu(vm) || !target_valid(vm, id) do return {}, false
	if cam.kind != .Struct {
		loki.vm_raise(vm, "the camera is null")
		return {}, false
	}
	t := &gpu.targets[id - 1]
	view, proj, _ := camera_matrices(cam, f32(t.w) / f32(max(t.h, 1)))
	return proj * view, true
}

// 16 floats, column by column (GLSL's mat4 layout).
@(private)
matrix_slice :: proc(vm: ^loki.VM, m: Mat4) -> loki.Value {
	out: [16]f32
	for col in 0 ..< 4 {
		for row in 0 ..< 4 do out[col * 4 + row] = m[row, col]
	}
	return new_float_slice(vm, out[:])
}

@(private)
matrix_from_slice :: proc(vm: ^loki.VM, v: loki.Value) -> (Mat4, bool) {
	items := floats_of(v)
	if len(items) != 16 {
		loki.vm_raise(vm, "g3d: matrix needs 16 floats (got %d)", len(items))
		return Mat4(1), false
	}
	m: Mat4
	for col in 0 ..< 4 {
		for row in 0 ..< 4 do m[row, col] = items[col * 4 + row]
	}
	return m, true
}

@(private)
colour4 :: proc(r, g, b: loki.Value, intensity: f32) -> [4]f32 {
	k := max(intensity, 0) / 255
	return {f32(byte_of(r)) * k, f32(byte_of(g)) * k, f32(byte_of(b)) * k, intensity}
}

// --- meshes ------------------------------------------------------------------------------------------

@(private)
Builder :: struct {
	verts: [dynamic]f32,
	idx:   [dynamic]u32,
}

@(private)
builder :: proc() -> Builder {
	return {make([dynamic]f32, context.temp_allocator), make([dynamic]u32, context.temp_allocator)}
}

@(private)
vertex :: proc(b: ^Builder, p, n: Vec3, u, v: f32, col := [4]f32{1, 1, 1, 1}) -> u32 {
	append(&b.verts, p.x, p.y, p.z, n.x, n.y, n.z, u, v, col.x, col.y, col.z, col.w)
	return u32(len(b.verts) / FLOATS_PER_VERTEX - 1)
}

@(private)
position :: proc(b: ^Builder, i: u32) -> Vec3 {
	o := int(i) * FLOATS_PER_VERTEX
	return {b.verts[o], b.verts[o + 1], b.verts[o + 2]}
}

// A triangle, wound counter-clockwise as seen from the side `outward`
// points to, whatever order the corners come in.
@(private)
triangle :: proc(b: ^Builder, i0, i1, i2: u32, outward: Vec3) {
	p0, p1, p2 := position(b, i0), position(b, i1), position(b, i2)
	if linalg.dot(linalg.cross(p1 - p0, p2 - p0), outward) < 0 {
		append(&b.idx, i0, i2, i1)
	} else {
		append(&b.idx, i0, i1, i2)
	}
}

// A flat quad from four corners in order around its edge.
@(private)
quad :: proc(b: ^Builder, c: [4]Vec3, n: Vec3, uv := [4][2]f32{{0, 1}, {1, 1}, {1, 0}, {0, 0}}) {
	i: [4]u32
	for k in 0 ..< 4 do i[k] = vertex(b, c[k], n, uv[k].x, uv[k].y)
	triangle(b, i[0], i[1], i[2], n)
	triangle(b, i[0], i[2], i[3], n)
}

@(private)
make_box :: proc(w, h, d: f32) -> Builder {
	b := builder()
	x, y, z := w / 2, h / 2, d / 2
	quad(&b, {{-x, -y, z}, {x, -y, z}, {x, y, z}, {-x, y, z}}, {0, 0, 1})       // front
	quad(&b, {{x, -y, -z}, {-x, -y, -z}, {-x, y, -z}, {x, y, -z}}, {0, 0, -1})   // back
	quad(&b, {{x, -y, z}, {x, -y, -z}, {x, y, -z}, {x, y, z}}, {1, 0, 0})        // right
	quad(&b, {{-x, -y, -z}, {-x, -y, z}, {-x, y, z}, {-x, y, -z}}, {-1, 0, 0})   // left
	quad(&b, {{-x, y, z}, {x, y, z}, {x, y, -z}, {-x, y, -z}}, {0, 1, 0})        // top
	quad(&b, {{-x, -y, -z}, {x, -y, -z}, {x, -y, z}, {-x, -y, z}}, {0, -1, 0})   // bottom
	return b
}

@(private)
make_plane :: proc(w, d, uv_repeat: f32) -> Builder {
	b := builder()
	x, z := w / 2, d / 2
	r := uv_repeat if uv_repeat > 0 else 1
	quad(&b, {{-x, 0, z}, {x, 0, z}, {x, 0, -z}, {-x, 0, -z}}, {0, 1, 0}, {{0, r}, {r, r}, {r, 0}, {0, 0}})
	return b
}

@(private)
make_sphere :: proc(radius: f32, segments: int) -> Builder {
	b := builder()
	rings := max(segments / 2, 2)
	for ring in 0 ..= rings {
		v := f32(ring) / f32(rings)
		phi := v * math.PI
		for seg in 0 ..= segments {
			u := f32(seg) / f32(segments)
			theta := u * 2 * math.PI
			n := Vec3{math.sin(phi) * math.cos(theta), math.cos(phi), math.sin(phi) * math.sin(theta)}
			_ = vertex(&b, n * radius, n, u, v)
		}
	}
	row := u32(segments + 1)
	for ring in 0 ..< rings {
		for seg in 0 ..< segments {
			a := u32(ring) * row + u32(seg)
			c := a + row
			mid := linalg.normalize0(position(&b, a) + position(&b, c + 1))
			if ring != 0 do triangle(&b, a, a + 1, c + 1, mid)           // no slivers at the poles
			if ring != rings - 1 do triangle(&b, a, c + 1, c, mid)
		}
	}
	return b
}

@(private)
make_cylinder :: proc(radius, height: f32, segments: int) -> Builder {
	b := builder()
	h := height / 2
	for seg in 0 ..< segments {
		t0 := f32(seg) / f32(segments) * 2 * math.PI
		t1 := f32(seg + 1) / f32(segments) * 2 * math.PI
		d0 := Vec3{math.cos(t0), 0, math.sin(t0)}
		d1 := Vec3{math.cos(t1), 0, math.sin(t1)}
		u0, u1 := f32(seg) / f32(segments), f32(seg + 1) / f32(segments)
		// side: smooth normals
		i0 := vertex(&b, d0 * radius + Vec3{0, -h, 0}, d0, u0, 1)
		i1 := vertex(&b, d1 * radius + Vec3{0, -h, 0}, d1, u1, 1)
		i2 := vertex(&b, d1 * radius + Vec3{0, h, 0}, d1, u1, 0)
		i3 := vertex(&b, d0 * radius + Vec3{0, h, 0}, d0, u0, 0)
		out := linalg.normalize0(d0 + d1)
		triangle(&b, i0, i1, i2, out)
		triangle(&b, i0, i2, i3, out)
		// caps
		for side in ([2]f32{1, -1}) {
			n := Vec3{0, side, 0}
			c := vertex(&b, {0, h * side, 0}, n, 0.5, 0.5)
			e0 := vertex(&b, d0 * radius + Vec3{0, h * side, 0}, n, 0.5 + d0.x / 2, 0.5 + d0.z / 2)
			e1 := vertex(&b, d1 * radius + Vec3{0, h * side, 0}, n, 0.5 + d1.x / 2, 0.5 + d1.z / 2)
			triangle(&b, c, e0, e1, n)
		}
	}
	return b
}

// A point on top of a disc, with smooth sides.
@(private)
make_cone :: proc(radius, height: f32, segments: int) -> Builder {
	b := builder()
	h := height / 2
	slope :: proc(d: Vec3, radius, height: f32) -> Vec3 {
		return linalg.normalize0(d * height + Vec3{0, radius, 0})
	}
	for seg in 0 ..< segments {
		t0 := f32(seg) / f32(segments) * 2 * math.PI
		t1 := f32(seg + 1) / f32(segments) * 2 * math.PI
		d0 := Vec3{math.cos(t0), 0, math.sin(t0)}
		d1 := Vec3{math.cos(t1), 0, math.sin(t1)}
		u0, u1 := f32(seg) / f32(segments), f32(seg + 1) / f32(segments)
		out := slope(linalg.normalize0(d0 + d1), radius, height)
		i0 := vertex(&b, d0 * radius + Vec3{0, -h, 0}, slope(d0, radius, height), u0, 1)
		i1 := vertex(&b, d1 * radius + Vec3{0, -h, 0}, slope(d1, radius, height), u1, 1)
		tip := vertex(&b, {0, h, 0}, out, (u0 + u1) / 2, 0)
		triangle(&b, i0, i1, tip, out)
		n := Vec3{0, -1, 0}
		c := vertex(&b, {0, -h, 0}, n, 0.5, 0.5)
		e0 := vertex(&b, d0 * radius + Vec3{0, -h, 0}, n, 0.5 + d0.x / 2, 0.5 + d0.z / 2)
		e1 := vertex(&b, d1 * radius + Vec3{0, -h, 0}, n, 0.5 + d1.x / 2, 0.5 + d1.z / 2)
		triangle(&b, c, e0, e1, n)
	}
	return b
}

@(private)
make_ring :: proc(inner, outer: f32, segments: int) -> Builder {
	b := builder()
	n := Vec3{0, 1, 0}
	for seg in 0 ..= segments {
		u := f32(seg) / f32(segments)
		d := Vec3{math.cos(u * 2 * math.PI), 0, math.sin(u * 2 * math.PI)}
		_ = vertex(&b, d * inner, n, u, 1)
		_ = vertex(&b, d * outer, n, u, 0)
		if seg == 0 do continue
		i := u32(seg) * 2
		triangle(&b, i - 2, i - 1, i + 1, n)
		if inner != 0 do triangle(&b, i - 2, i + 1, i, n)
	}
	return b
}

@(private)
make_torus :: proc(radius, tube: f32, segments, sides: int) -> Builder {
	b := builder()
	for seg in 0 ..= segments {
		u := f32(seg) / f32(segments)
		d := Vec3{math.cos(u * 2 * math.PI), 0, math.sin(u * 2 * math.PI)}
		for side in 0 ..= sides {
			v := f32(side) / f32(sides)
			n := d * math.cos(v * 2 * math.PI) + Vec3{0, math.sin(v * 2 * math.PI), 0}
			_ = vertex(&b, d * radius + n * tube, n, u, v)
		}
	}
	row := u32(sides + 1)
	normal_at :: proc(b: ^Builder, i: u32) -> Vec3 {
		o := int(i) * FLOATS_PER_VERTEX
		return {b.verts[o + 3], b.verts[o + 4], b.verts[o + 5]}
	}
	for seg in 0 ..< u32(segments) {
		for side in 0 ..< u32(sides) {
			a := seg * row + side
			c := a + row
			out := normal_at(&b, a) + normal_at(&b, c + 1)
			triangle(&b, a, a + 1, c + 1, out)
			triangle(&b, a, c + 1, c, out)
		}
	}
	return b
}

// A cylinder with half spheres for ends; as short as it is wide, a sphere.
@(private)
make_capsule :: proc(radius, height: f32, segments: int) -> Builder {
	b := builder()
	half := max(height / 2 - radius, 0) // of the straight part
	arc := max(segments / 4, 2)         // rings from a pole to the straight part
	total := math.PI * radius + 2 * half
	for ring in 0 ..= 2 * arc + 1 {
		upper := ring <= arc
		phi := f32(ring if upper else ring - 1) / f32(arc) * math.PI / 2
		y := half if upper else -half
		v := (phi * radius + (0 if upper else 2 * half)) / max(total, 1e-6)
		for seg in 0 ..= segments {
			u := f32(seg) / f32(segments)
			n := Vec3{math.sin(phi) * math.cos(u * 2 * math.PI), math.cos(phi), math.sin(phi) * math.sin(u * 2 * math.PI)}
			_ = vertex(&b, n * radius + Vec3{0, y, 0}, n, u, v)
		}
	}
	row := u32(segments + 1)
	last := 2 * arc
	for ring in 0 ..= last {
		if ring == arc && half == 0 do continue // nothing between the halves
		for seg in 0 ..< segments {
			a := u32(ring) * row + u32(seg)
			c := a + row
			mid := (f32(seg) + 0.5) / f32(segments) * 2 * math.PI
			out := Vec3{math.cos(mid), 0, math.sin(mid)}
			if ring < arc do out.y = 1
			if ring > arc do out.y = -1
			if ring != 0 do triangle(&b, a, a + 1, c + 1, out)
			if ring != last do triangle(&b, a, c + 1, c, out)
		}
	}
	return b
}

// Wavefront OBJ: v, vt, vn and f (polygons as fans; negative indices
// count from the end). Faces without normals get flat ones.
@(private)
parse_obj :: proc(text: string) -> (Builder, bool) {
	b := builder()
	ps := make([dynamic]Vec3, context.temp_allocator)
	ts := make([dynamic][2]f32, context.temp_allocator)
	ns := make([dynamic]Vec3, context.temp_allocator)
	rest := text
	for line in strings.split_lines_iterator(&rest) {
		l := strings.trim_space(line)
		fields := strings.fields(l, context.temp_allocator)
		if len(fields) == 0 do continue
		switch fields[0] {
		case "v":
			if len(fields) < 4 do return b, false
			append(&ps, Vec3{pf(fields[1]), pf(fields[2]), pf(fields[3])})
		case "vt":
			if len(fields) < 3 do return b, false
			append(&ts, [2]f32{pf(fields[1]), 1 - pf(fields[2])}) // OBJ's v goes up
		case "vn":
			if len(fields) < 4 do return b, false
			append(&ns, Vec3{pf(fields[1]), pf(fields[2]), pf(fields[3])})
		case "f":
			corners := make([dynamic]u32, context.temp_allocator)
			flat := false
			for corner in fields[1:] {
				parts := strings.split(corner, "/", context.temp_allocator)
				pi, ok := obj_index(parts[0], len(ps))
				if !ok do return b, false
				uv := [2]f32{0, 0}
				if len(parts) > 1 && parts[1] != "" {
					if ti, tok := obj_index(parts[1], len(ts)); tok do uv = ts[ti]
				}
				n := Vec3{0, 0, 0}
				if len(parts) > 2 && parts[2] != "" {
					if ni, nok := obj_index(parts[2], len(ns)); nok do n = ns[ni]
				} else {
					flat = true
				}
				append(&corners, vertex(&b, ps[pi], n, uv.x, uv.y))
			}
			if len(corners) < 3 do continue
			if flat {
				p0, p1, p2 := position(&b, corners[0]), position(&b, corners[1]), position(&b, corners[2])
				fnorm := linalg.normalize0(linalg.cross(p1 - p0, p2 - p0))
				for ci in corners {
					o := int(ci) * FLOATS_PER_VERTEX
					b.verts[o + 3], b.verts[o + 4], b.verts[o + 5] = fnorm.x, fnorm.y, fnorm.z
				}
			}
			for k in 1 ..< len(corners) - 1 do append(&b.idx, corners[0], corners[k], corners[k + 1])
		}
	}
	return b, len(b.idx) > 0
}

@(private)
pf :: proc(s: string) -> f32 {
	v, _ := strconv.parse_f32(s)
	return v
}

@(private)
obj_index :: proc(s: string, count: int) -> (int, bool) {
	i, ok := strconv.parse_int(s)
	if !ok do return 0, false
	if i < 0 do i = count + i + 1
	if i < 1 || i > count do return 0, false
	return i - 1, true
}

@(private)
mesh_handle :: proc(vm: ^loki.VM, b: Builder) -> loki.Value {
	if no_gpu(vm) do return {}
	if len(b.idx) == 0 {
		loki.vm_raise(vm, "g3d: the mesh has no triangles")
		return {}
	}
	v := new_handle(vm, "g3d.Mesh", add_mesh(b))
	loki.struct_set(v, "vertices", loki.int_value(i64(len(b.verts) / FLOATS_PER_VERTEX)))
	loki.struct_set(v, "triangles", loki.int_value(i64(len(b.idx) / 3)))
	return v
}

// How large it is, for what asks whether it is in the picture.
@(private)
measure :: proc(m: ^Mesh_Data, verts: []f32) {
	m.reach, m.top = 0, 0
	low, high := Vec3(1e30), Vec3(-1e30)
	for i := 0; i < len(verts); i += FLOATS_PER_VERTEX {
		at := Vec3{verts[i], verts[i + 1], verts[i + 2]}
		m.reach, m.top = max(m.reach, linalg.length(at)), max(m.top, at.y)
		low, high = linalg.min(low, at), linalg.max(high, at)
	}
	m.middle, m.half = (low + high) / 2, (high - low) / 2
}

@(private)
add_mesh :: proc(b: Builder) -> int {
	m := Mesh_Data{used = true, indices = u32(len(b.idx)), vertex_count = u32(len(b.verts) / FLOATS_PER_VERTEX)}
	measure(&m, b.verts[:])
	m.vbuf = create_buffer({.VERTEX}, raw_data(b.verts), u32(len(b.verts) * 4))
	m.ibuf = create_buffer({.INDEX}, raw_data(b.idx), u32(len(b.idx) * 4))
	for x, i in g3d.meshes {
		if !x.used {
			g3d.meshes[i] = m
			return i + 1
		}
	}
	append(&g3d.meshes, m)
	return len(g3d.meshes)
}

@(private)
free_mesh :: proc(m: ^Mesh_Data) {
	draw_held() // it may be waiting for that
	if m.vbuf > 0 do free_buffer(&gpu.buffers[m.vbuf - 1])
	if m.ibuf > 0 do free_buffer(&gpu.buffers[m.ibuf - 1])
	m^ = {}
}
