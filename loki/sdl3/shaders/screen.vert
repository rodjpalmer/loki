#version 450
// loki/sdl3: one triangle over the whole target, for the sky of sdl:g3d and sdl:effects
layout(location = 0) out vec2 v_uv;

void main() {
    v_uv = vec2(float((gl_VertexIndex << 1) & 2), float(gl_VertexIndex & 2));
    gl_Position = vec4(v_uv.x * 2.0 - 1.0, 1.0 - v_uv.y * 2.0, 1.0, 1.0);    // as far away as can be
}
