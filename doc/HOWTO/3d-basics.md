# HOWTO — 3D Basics

`sdl:g3d` draws 3D scenes without shaders. Every call is in [API — `sdl:g3d`](../API/sdl_g3d.md). `examples/3d/scene.loki` is a larger scene with lights, textures and a shader of its own.

Each example is a whole script.

## A Spinning Cube

3D works in three steps:

1. Open the window with `window_open_3d`, and make a target: an image to draw the scene into.
2. Draw the scene between `g3d.begin` and `g3d.end`.
3. Draw the target to the window like any image, and 2D on top of it.

```c
import "sdl:gpu";
import "sdl:g3d";

Event ev = {};
gpu.Target view;
g3d.Camera cam;
g3d.Mesh cube;
float angle = 0;

bool init() {
    if (!window_open_3d("3D", 800, 600)) {
        print("no 3D window:", sdl_error());
        return false;
    }
    view = gpu.window_target(4);                        // follows the window; 4: smooth edges
    cam = g3d.Camera{.x = 3, .y = 2, .z = 5};           // looks at 0, 0, 0
    cube = g3d.cube(1);
    return true;
}

bool frame(float dt) {
    while (poll_event(ev)) if (ev.type == .Quit) return false;
    angle += 45 * dt;

    g3d.begin(view, cam, 20, 24, 32);                   // the background colour
    g3d.sun(-0.5, -1, -0.3, 255, 244, 230, 1);          // direction, colour, strength
    g3d.ambient(90, 100, 120, 1);
    g3d.draw(cube, g3d.Transform{.y = 0.5, .yaw = angle}, g3d.material(220, 120, 60));
    g3d.grid(10, 10, 80, 80, 90);
    g3d.end();

    draw_texture(view.texture, 0, 0, window_width(), window_height());
    set_color(255, 255, 255, 255);
    draw_text("2D on top", 10, 10);
    present();
    return true;
}
```

Y points up, and angles are in degrees. Lights go back to their defaults at every `begin`, so set them each frame.

## Materials

```c
import "sdl:g3d";

g3d.Material shiny() {
    g3d.Material m = g3d.material(200, 30, 30);
    m.specular = 0.8;
    m.shininess = 64;
    return m;
}

g3d.Material glass() {
    g3d.Material m = g3d.material(150, 200, 255);
    m.a = 100;                          // see-through: draw these last, far ones first
    return m;
}

// null texture: a plain colour instead
g3d.Material crate(Texture t) {
    if (t == null) return g3d.material(160, 110, 60);
    return g3d.textured(t);             // t is from load_texture()
}
```

## Models from Files

`g3d.load_obj` reads Wavefront `.obj` files, and gives `null` if it can't. Load models in `init`, after opening the window.

```c
import "sdl:g3d";

g3d.Mesh tree;

void load_models() {
    tree = g3d.load_obj("tree.obj");
    if (tree == null) {
        print("no model:", sdl_error());
        tree = g3d.cylinder(0.2, 2, 16);            // something to look at meanwhile
    }
}

// call between g3d.begin and g3d.end
void draw_tree(float x, float z) {
    g3d.draw(tree, g3d.Transform{.x = x, .z = z, .scale = 0.5}, g3d.material(60, 140, 70));
}
```

## Labels over 3D Things

`g3d.project` tells you where a point in the scene lands in the target.

```c
import "sdl:gpu";
import "sdl:g3d";

// call after drawing view.texture to the window
void label(g3d.Camera cam, gpu.Target view, string s, float x, float y, float z) {
    float[] p = g3d.project(cam, view, x, y, z);
    if (p[0] < 0) return;                           // behind the camera
    // the target is in pixels, which high-DPI windows have more of
    float px = p[0] * window_width() / view.w;
    float py = p[1] * window_height() / view.h;
    draw_text(s, px, py);
}
```
