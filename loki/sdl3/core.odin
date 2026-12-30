// The global script API: window, events, keyboard and mouse basics, 2D
// drawing, textures, fonts and simple sounds. No import needed.
package loki_sdl3

import "base:runtime"
import "core:c"
import "core:strings"
import loki ".."
import SDL "vendor:sdl3"
import TTF "vendor:sdl3/ttf"

CORE_PRELUDE :: `
// ---- loki/sdl3 (global) -------------------------------------------------------

// Physical keys (SDL scancodes), for key_down() and Event.key.
enum Key {
    Unknown = 0,
    A = 4, B, C, D, E, F, G, H, I, J, K, L, M, N, O, P, Q, R, S, T, U, V, W, X, Y, Z,
    Num1 = 30, Num2, Num3, Num4, Num5, Num6, Num7, Num8, Num9, Num0,
    Return = 40, Escape, Backspace, Tab, Space,
    Minus = 45, Equals, LeftBracket, RightBracket, Backslash,
    Semicolon = 51, Apostrophe, Grave, Comma, Period, Slash,
    F1 = 58, F2, F3, F4, F5, F6, F7, F8, F9, F10, F11, F12,
    Insert = 73, Home, PageUp, Delete, End, PageDown, Right, Left, Down, Up,
    LCtrl = 224, LShift, LAlt, LGui, RCtrl, RShift, RAlt, RGui,
}

enum EventType {
    None, Quit, KeyDown, KeyUp, MouseDown, MouseUp, MouseMove, MouseWheel, Text, Resized,
    TextEditing,                                                  // IME composition
    GamepadAdded, GamepadRemoved, GamepadDown, GamepadUp, GamepadAxis,
    TouchDown, TouchUp, TouchMove,
    FileDropped, FocusGained, FocusLost,
    Dialog,                                                       // a file dialog closed
}

// Filled in by poll_event(). Only the fields that matter for each type are set.
class Event {
    EventType type;
    Key key;          // KeyDown, KeyUp
    bool repeat;      // KeyDown: auto-repeat
    int button;       // MouseDown, MouseUp: 1 left, 2 middle, 3 right
    float x, y;       // mouse or finger position in pixels; MouseWheel: scroll amount
    float dx, dy;     // MouseMove, TouchMove: motion since the last event
    string text;      // Text, TextEditing; FileDropped: the path;
                      // Dialog: the chosen paths, one per line ("" if cancelled)
    int w, h;         // Resized
    int id;           // Gamepad*: the pad (0, 1, ...); Touch*: the finger; Dialog: its id
    int control;      // GamepadDown/Up: a gamepad.Button; GamepadAxis: a gamepad.Axis
    float value;      // GamepadAxis: -1..1 (triggers 0..1); Touch*: pressure 0..1
}

enum Blend { None, Alpha, Add, Multiply }

class Texture { int id; int w; int h; }
class Sound   { int id; }

// window
extern bool   sdl_available();                             // true: this script has SDL3. Scripts without it have one that says false
extern void!  window_open(string title, int w, int h);
extern void!  window_open_3d(string title, int w, int h);  // with the GPU: see sdl:gpu, sdl:g3d
extern void   window_close();
extern void   window_title(string title);
extern int    window_width();
extern int    window_height();
extern void   set_vsync(bool on);
extern void   show_cursor(bool on);
extern void   text_input(bool on);

// input
extern bool   poll_event(Event e);
extern bool   key_down(Key k);
extern float  mouse_x();
extern float  mouse_y();
extern bool   mouse_down(int button);

// time
extern float  time();
extern void   sleep(int ms);

// drawing (in the current color)
extern void   set_color(int r, int g, int b, int a);
extern void   set_blend(Blend mode);
extern void   set_scale(float sx, float sy);
extern void   clear();
extern void   present();
extern void   draw_point(float x, float y);
extern void   draw_line(float x1, float y1, float x2, float y2);
extern void   draw_rect(float x, float y, float w, float h);
extern void   fill_rect(float x, float y, float w, float h);
extern void   set_clip_rect(float x, float y, float w, float h);
extern void   clear_clip_rect();
extern void   fill_rounded_rect(float x, float y, float w, float h, float radius);
extern void   draw_rounded_rect(float x, float y, float w, float h, float radius, float thickness = 1);
extern void   fill_circle(float cx, float cy, float radius);
extern void   draw_circle(float cx, float cy, float radius, float thickness = 1);
extern void   fill_triangle(float x1, float y1, float x2, float y2, float x3, float y3);
extern void   fill_gradient_rect(float x, float y, float w, float h,
                                 int r1, int g1, int b1, int a1,
                                 int r2, int g2, int b2, int a2, bool horizontal = false);
extern void   draw_text(string s, float x, float y);      // built-in 8x8 font, ASCII only

// fonts (TTF/OTF via SDL3_ttf): any language, emoji with a fallback font
class Font { int id; int height; }
extern Font!  load_font(string path, float size);
extern void   free_font(Font f);
extern void   add_fallback_font(Font f, Font fallback);    // used for characters f lacks
extern void   draw_string(Font f, string s, float x, float y);              // current color
extern void   draw_string_wrapped(Font f, string s, float x, float y, int width);
extern int    string_width(Font f, string s);
extern Texture! render_text_texture(Font f, string s);     // white RGBA32 texture (f == null -> 8x8 font)

// textures (PNG, JPG, BMP, ... via SDL3_image).
// In a 3D window they can also be used as materials (sdl:g3d, sdl:gpu).
extern Texture! load_texture(string path);
extern Texture! create_canvas(int w, int h);               // offscreen 2D render target texture
extern Texture! texture_from_bytes(binary rgba, int w, int h);              // 4 bytes a pixel, from the top left
extern void!  update_texture(Texture t, binary rgba, int x = 0, int y = 0, int w = 0, int h = 0);  // a part, or all of it
extern void!  mipmap_texture(Texture t);                   // smooth from afar in 3D: call it once
extern void   repeat_texture(Texture t, bool repeat);      // in 3D, past its edges: false goes on with the last pixel
extern void   set_target(Texture t);                       // redirect 2D drawing to canvas (null = window)
extern void   free_texture(Texture t);
extern void   draw_texture(Texture t, float x, float y, float w, float h);
extern void   draw_texture_ex(Texture t, float sx, float sy, float sw, float sh,
                              float x, float y, float w, float h, float angle, bool flip_x);
extern void   tint_texture(Texture t, int r, int g, int b, int a);
extern void   smooth_texture(Texture t, bool smooth);

// simple sounds (WAV). play_sound restarts the sound.
// For mixing, volume, pitch, pan and looping, import "sdl:audio".
extern Sound! load_sound(string path);
extern void   free_sound(Sound s);
extern void   play_sound(Sound s);
extern void   stop_sound(Sound s);
extern void   sound_volume(Sound s, float gain);
`

// id = index + 1; nil once freed. A texture that wraps a render target's
// image is owned by the target (gpu.odin) and isn't freed through here.
@(private)
textures: [dynamic]^SDL.Texture
@(private)
fonts: [dynamic]^TTF.Font

@(private)
register_core :: proc(vm: ^loki.VM) {
	loki.vm_add_prelude(vm, "sdl3", CORE_PRELUDE)

	bind_main(vm, "sdl_available", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return loki.bool_value(true) // loki/modules binds the one for scripts without SDL3
	})
	bind_main(vm, "window_open", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !create_window(cstr(a[0]), c.int(a[1].i), c.int(a[2].i), false) do return sdl_failed(vm, "can't open the window")
		return {}
	})
	bind_main(vm, "window_open_3d", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if state.window != nil && state.gpu == nil do return loki.vm_fail(vm, .Failed, "the window is already open, without 3D")
		if !create_window(cstr(a[0]), c.int(a[1].i), c.int(a[2].i), true) do return sdl_failed(vm, "can't open a 3D window")
		return {}
	})
	bind_main(vm, "window_close", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value { close_window(); return {} })
	bind_main(vm, "window_title", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if state.window != nil do _ = SDL.SetWindowTitle(state.window, cstr(a[0]))
		return {}
	})
	bind_main(vm, "window_width", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		w, h: c.int
		if state.window != nil do _ = SDL.GetWindowSize(state.window, &w, &h)
		return loki.int_value(i64(w))
	})
	bind_main(vm, "window_height", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		w, h: c.int
		if state.window != nil do _ = SDL.GetWindowSize(state.window, &w, &h)
		return loki.int_value(i64(h))
	})
	bind_main(vm, "set_vsync", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if state.renderer != nil do _ = SDL.SetRenderVSync(state.renderer, 1 if a[0].b else 0)
		return {}
	})
	bind_main(vm, "show_cursor", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if a[0].b {
			_ = SDL.ShowCursor()
		} else {
			_ = SDL.HideCursor()
		}
		return {}
	})
	bind_main(vm, "text_input", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if state.window == nil do return {}
		if a[0].b {
			_ = SDL.StartTextInput(state.window)
		} else {
			_ = SDL.StopTextInput(state.window)
		}
		return {}
	})

	bind_main(vm, "poll_event", poll_event)
	bind_main(vm, "key_down", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		n: c.int
		keys := SDL.GetKeyboardState(&n)
		k := a[0].i
		return loki.bool_value(keys != nil && k >= 0 && k < i64(n) && keys[k])
	})
	bind_main(vm, "mouse_x", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		x, y: f32
		_ = SDL.GetMouseState(&x, &y)
		return loki.float_value(f64(x))
	})
	bind_main(vm, "mouse_y", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		x, y: f32
		_ = SDL.GetMouseState(&x, &y)
		return loki.float_value(f64(y))
	})
	bind_main(vm, "mouse_down", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		x, y: f32
		buttons := SDL.GetMouseState(&x, &y)
		b := a[0].i
		if b < 1 || b > 5 do return loki.bool_value(false)
		return loki.bool_value(SDL.MouseButtonFlag(b - 1) in buttons)
	})

	loki.vm_bind(vm, "time", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return loki.float_value(f64(SDL.GetTicks() - state.start_ticks) / 1000.0)
	})
	loki.vm_bind(vm, "sleep", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if a[0].i > 0 do SDL.Delay(u32(a[0].i))
		return {}
	})

	bind_main(vm, "set_color", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if r := renderer_or_raise(vm); r != nil {
			_ = SDL.SetRenderDrawColor(r, byte_of(a[0]), byte_of(a[1]), byte_of(a[2]), byte_of(a[3]))
		}
		return {}
	})
	bind_main(vm, "set_blend", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if r := renderer_or_raise(vm); r != nil {
			mode: SDL.BlendMode
			switch a[0].i {
			case 1: mode = SDL.BLENDMODE_BLEND
			case 2: mode = SDL.BLENDMODE_ADD
			case 3: mode = SDL.BLENDMODE_MOD
			}
			_ = SDL.SetRenderDrawBlendMode(r, mode)
		}
		return {}
	})
	bind_main(vm, "set_scale", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if r := renderer_or_raise(vm); r != nil do _ = SDL.SetRenderScale(r, num(a[0]), num(a[1]))
		return {}
	})
	bind_main(vm, "clear", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if r := renderer_or_raise(vm); r != nil do _ = SDL.RenderClear(r)
		return {}
	})
	bind_main(vm, "present", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		audio_update()
		if r := renderer_or_raise(vm); r != nil {
			gpu_before_present(vm)
			_ = SDL.RenderPresent(r)
			fill_mipmaps()
		}
		return {}
	})
	bind_main(vm, "draw_point", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if r := renderer_or_raise(vm); r != nil do _ = SDL.RenderPoint(r, num(a[0]), num(a[1]))
		return {}
	})
	bind_main(vm, "draw_line", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if r := renderer_or_raise(vm); r != nil do _ = SDL.RenderLine(r, num(a[0]), num(a[1]), num(a[2]), num(a[3]))
		return {}
	})
	bind_main(vm, "draw_rect", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if r := renderer_or_raise(vm); r != nil {
			rect := frect(a[0], a[1], a[2], a[3])
			_ = SDL.RenderRect(r, &rect)
		}
		return {}
	})
	bind_main(vm, "fill_rect", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if r := renderer_or_raise(vm); r != nil {
			rect := frect(a[0], a[1], a[2], a[3])
			_ = SDL.RenderFillRect(r, &rect)
		}
		return {}
	})
	bind_main(vm, "draw_text", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if r := renderer_or_raise(vm); r != nil do _ = SDL.RenderDebugText(r, num(a[1]), num(a[2]), cstr(a[0]))
		return {}
	})

	bind_main(vm, "load_font", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if renderer_or_raise(vm) == nil do return {}
		io := open_io(vm, loki.as_string(a[0])) if state.ttf_ok else nil
		f := TTF.OpenFontIO(io, true, num(a[1])) if io != nil else nil // closes io with the font
		if f == nil do return load_failed(vm, a[0])
		append(&fonts, f)
		v := new_handle(vm, "Font", len(fonts))
		loki.struct_set(v, "height", loki.int_value(i64(TTF.GetFontHeight(f))))
		return v
	})
	bind_main(vm, "free_font", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		id := handle_id(a[0])
		if id >= 1 && id <= len(fonts) && fonts[id - 1] != nil {
			TTF.CloseFont(fonts[id - 1])
			fonts[id - 1] = nil
		}
		return {}
	})
	bind_main(vm, "add_fallback_font", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		f := font(vm, a[0])
		fb := font(vm, a[1])
		if f != nil && fb != nil do _ = TTF.AddFallbackFont(f, fb)
		return {}
	})
	bind_main(vm, "draw_string", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		draw_font_text(vm, a[0], a[1], num(a[2]), num(a[3]), 0)
		return {}
	})
	bind_main(vm, "draw_string_wrapped", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		draw_font_text(vm, a[0], a[1], num(a[2]), num(a[3]), int(a[4].i))
		return {}
	})
	bind_main(vm, "string_width", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		f := font(vm, a[0])
		s := loki.as_string(a[1])
		if f == nil || len(s) == 0 do return loki.int_value(0)
		w, h: c.int
		_ = TTF.GetStringSize(f, raw_data(s), c.size_t(len(s)), &w, &h)
		return loki.int_value(i64(w))
	})

	bind_main(vm, "load_texture", load_texture)
	bind_main(vm, "free_texture", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		id := handle_id(a[0])
		if id >= 1 && id <= len(textures) && textures[id - 1] != nil {
			if gpu_owns_texture(id) {
				loki.vm_raise(vm, "this texture belongs to a render target: free the target instead")
				return {}
			}
			release_mipmaps(id)
			g3d_forget(id)
			delete_key(&gpu.clamped, id)
			SDL.DestroyTexture(textures[id - 1])
			textures[id - 1] = nil
		}
		return {}
	})
	bind_main(vm, "texture_from_bytes", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		r := renderer_or_raise(vm)
		if r == nil do return {}
		pixels, w, h := loki.as_bytes(a[0]), a[1].i, a[2].i
		if w < 1 || h < 1 || w > 16384 || h > 16384 || i64(len(pixels)) != w * h * 4 {
			return loki.vm_fail(vm, .Invalid, "texture_from_bytes: %d x %d pixels need %d bytes, 4 each, and there are %d", w, h, w * h * 4, len(pixels))
		}
		t := SDL.CreateTexture(r, .RGBA32, .STATIC, c.int(w), c.int(h))
		if t == nil do return sdl_failed(vm, "texture_from_bytes")
		if !SDL.UpdateTexture(t, nil, raw_data(pixels), c.int(w * 4)) {
			SDL.DestroyTexture(t)
			return sdl_failed(vm, "texture_from_bytes")
		}
		_ = SDL.SetTextureBlendMode(t, SDL.BLENDMODE_BLEND)
		_ = SDL.SetTextureScaleMode(t, .LINEAR)
		return texture_handle(vm, t)
	})
	bind_main(vm, "update_texture", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		t := texture(vm, a[0])
		if t == nil do return {}
		id := handle_id(a[0])
		if gpu_owns_texture(id) do return loki.vm_fail(vm, .Invalid, "update_texture: this texture belongs to a render target")
		tw, th: f32
		_ = SDL.GetTextureSize(t, &tw, &th)
		pixels, x, y, w, h := loki.as_bytes(a[1]), a[2].i, a[3].i, a[4].i, a[5].i
		if w == 0 do w = i64(tw) - x
		if h == 0 do h = i64(th) - y
		if x < 0 || y < 0 || w < 1 || h < 1 || w > i64(tw) - x || h > i64(th) - y {
			return loki.vm_fail(vm, .Invalid, "update_texture: %d x %d pixels at %d, %d don't fit in %d x %d", w, h, x, y, int(tw), int(th))
		}
		if i64(len(pixels)) != w * h * 4 {
			return loki.vm_fail(vm, .Invalid, "update_texture: %d x %d pixels need %d bytes, 4 each, and there are %d", w, h, w * h * 4, len(pixels))
		}
		if (^SDL.Texture)(t).format != .RGBA32 {
			return loki.vm_fail(vm, .Invalid, "update_texture: only for textures from texture_from_bytes and create_canvas")
		}
		at := SDL.Rect{c.int(x), c.int(y), c.int(w), c.int(h)}
		if !SDL.UpdateTexture(t, &at, raw_data(pixels), c.int(w * 4)) do return sdl_failed(vm, "update_texture")
		if gpu_has_mipmaps(id) && !make_mipmaps(id, t) do return sdl_failed(vm, "update_texture")
		return {}
	})
	bind_main(vm, "repeat_texture", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if texture(vm, a[0]) == nil do return {}
		id := handle_id(a[0])
		if gpu.clamped == nil do gpu.clamped = make(map[int]bool, runtime.heap_allocator())
		if a[1].b do delete_key(&gpu.clamped, id)
		else do gpu.clamped[id] = true
		return {}
	})
	bind_main(vm, "mipmap_texture", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		t := texture(vm, a[0])
		if t == nil do return {}
		id := handle_id(a[0])
		if gpu_owns_texture(id) do return loki.vm_fail(vm, .Invalid, "mipmap_texture: this texture belongs to a render target")
		if state.gpu == nil do return {} // 2D windows don't need them
		if !make_mipmaps(id, t) do return sdl_failed(vm, "mipmap_texture")
		return {}
	})
	bind_main(vm, "draw_texture", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		r := renderer_or_raise(vm)
		t := texture(vm, a[0])
		if r == nil || t == nil do return {}
		dst := frect(a[1], a[2], a[3], a[4])
		_ = SDL.RenderTexture(r, t, nil, &dst)
		return {}
	})
	bind_main(vm, "draw_texture_ex", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		r := renderer_or_raise(vm)
		t := texture(vm, a[0])
		if r == nil || t == nil do return {}
		src := frect(a[1], a[2], a[3], a[4])
		dst := frect(a[5], a[6], a[7], a[8])
		flip := SDL.FlipMode.HORIZONTAL if a[10].b else SDL.FlipMode.NONE
		_ = SDL.RenderTextureRotated(r, t, &src, &dst, a[9].f, nil, flip)
		return {}
	})
	bind_main(vm, "tint_texture", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if t := texture(vm, a[0]); t != nil {
			_ = SDL.SetTextureColorMod(t, byte_of(a[1]), byte_of(a[2]), byte_of(a[3]))
			_ = SDL.SetTextureAlphaMod(t, byte_of(a[4]))
		}
		return {}
	})
	bind_main(vm, "smooth_texture", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if t := texture(vm, a[0]); t != nil {
			_ = SDL.SetTextureScaleMode(t, SDL.ScaleMode.LINEAR if a[1].b else SDL.ScaleMode.NEAREST)
		}
		return {}
	})

	// simple sounds: a thin layer over the mixer in audio.odin
	bind_main(vm, "load_sound", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		id := sound_load(vm, a[0])
		if id == 0 do return load_failed(vm, a[0])
		return new_handle(vm, "Sound", id)
	})
	bind_main(vm, "free_sound", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		sound_free(handle_id(a[0]))
		return {}
	})
	bind_main(vm, "play_sound", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		id := handle_id(a[0])
		if !sound_valid(id) {
			loki.vm_raise(vm, "invalid or freed sound")
			return {}
		}
		sound_stop_simple(id)
		sound_play_simple(id)
		return {}
	})
	bind_main(vm, "stop_sound", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		sound_stop_simple(handle_id(a[0]))
		return {}
	})
	bind_main(vm, "sound_volume", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		sound_set_simple_volume(handle_id(a[0]), num(a[1]))
		return {}
	})
	register_core_ui2d(vm)
}

// Every texture, before the renderer goes (render targets' are already gone).
@(private)
core_release_textures :: proc() {
	for t in textures {
		if t != nil do SDL.DestroyTexture(t)
	}
	delete(textures)
	textures = nil
}

@(private)
core_shutdown :: proc() {
	for f in fonts {
		if f != nil do TTF.CloseFont(f)
	}
	delete(fonts)
	fonts = nil
}

// ---------------------------------------------------------------------------
// Events
// ---------------------------------------------------------------------------

// Script EventType values (see CORE_PRELUDE).
@(private)
Ev :: enum i64 {
	None, Quit, KeyDown, KeyUp, MouseDown, MouseUp, MouseMove, MouseWheel, Text, Resized,
	TextEditing,
	GamepadAdded, GamepadRemoved, GamepadDown, GamepadUp, GamepadAxis,
	TouchDown, TouchUp, TouchMove,
	FileDropped, FocusGained, FocusLost,
	Dialog,
}

// Waits for nothing: returns false at once when the queue is empty.
// Events this library doesn't translate are skipped.
@(private)
poll_event :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	e := a[0]
	if e.kind != .Struct {
		loki.vm_raise(vm, "poll_event: the event is null (create one with Event e = {{}};)")
		return {}
	}
	audio_update()

	// A finished file dialog is reported like any other event.
	if id, text, ok := dialog_take(); ok {
		if vm.root != "" { // only what is inside
			shown := make([dynamic]string, context.temp_allocator)
			for path in strings.split_lines_iterator(&text) {
				if p := loki.vm_shown_path(vm, path); p != "" do append(&shown, p)
			}
			text = strings.join(shown[:], "\n", context.temp_allocator)
		}
		picked := text
		for path in strings.split_lines_iterator(&picked) do loki.vm_give(vm, path)
		set_event(vm, e, Event_Fields{type = .Dialog, id = i64(id), text = text})
		return loki.bool_value(true)
	}

	ev: SDL.Event
	for SDL.PollEvent(&ev) {
		f: Event_Fields
		#partial switch ev.type {
		case .QUIT:
			f.type = .Quit
		case .KEY_DOWN, .KEY_UP:
			f.type = Ev.KeyDown if ev.type == .KEY_DOWN else Ev.KeyUp
			f.key = i64(ev.key.scancode)
			f.repeat = ev.key.repeat
		case .MOUSE_BUTTON_DOWN, .MOUSE_BUTTON_UP:
			f.type = Ev.MouseDown if ev.type == .MOUSE_BUTTON_DOWN else Ev.MouseUp
			f.button = i64(ev.button.button)
			f.x, f.y = f64(ev.button.x), f64(ev.button.y)
		case .MOUSE_MOTION:
			f.type = .MouseMove
			f.x, f.y = f64(ev.motion.x), f64(ev.motion.y)
			f.dx, f.dy = f64(ev.motion.xrel), f64(ev.motion.yrel)
		case .MOUSE_WHEEL:
			f.type = .MouseWheel
			f.x, f.y = f64(ev.wheel.x), f64(ev.wheel.y)
		case .TEXT_INPUT:
			f.type = .Text
			f.text = string(ev.text.text)
		case .TEXT_EDITING:
			f.type = .TextEditing
			f.text = string(ev.edit.text)
		case .WINDOW_RESIZED:
			f.type = .Resized
			f.w, f.h = i64(ev.window.data1), i64(ev.window.data2)
		case .WINDOW_FOCUS_GAINED:
			f.type = .FocusGained
		case .WINDOW_FOCUS_LOST:
			f.type = .FocusLost
		case .DROP_FILE:
			f.type = .FileDropped
			loki.vm_give(vm, string(ev.drop.data))
			f.text = loki.vm_shown_path(vm, string(ev.drop.data))
			if f.text == "" do continue // outside the root
			f.x, f.y = f64(ev.drop.x), f64(ev.drop.y)
		case .GAMEPAD_ADDED:
			slot := gamepad_added(ev.gdevice.which)
			if slot < 0 do continue
			f.type = .GamepadAdded
			f.id = i64(slot)
		case .GAMEPAD_REMOVED:
			slot := gamepad_removed(ev.gdevice.which)
			if slot < 0 do continue
			f.type = .GamepadRemoved
			f.id = i64(slot)
		case .GAMEPAD_BUTTON_DOWN, .GAMEPAD_BUTTON_UP:
			slot := gamepad_slot(ev.gbutton.which)
			if slot < 0 do continue
			f.type = Ev.GamepadDown if ev.type == .GAMEPAD_BUTTON_DOWN else Ev.GamepadUp
			f.id = i64(slot)
			f.control = i64(ev.gbutton.button)
		case .GAMEPAD_AXIS_MOTION:
			slot := gamepad_slot(ev.gaxis.which)
			if slot < 0 do continue
			f.type = .GamepadAxis
			f.id = i64(slot)
			f.control = i64(ev.gaxis.axis)
			f.value = f64(axis_value(SDL.GamepadAxis(ev.gaxis.axis), ev.gaxis.value))
		case .FINGER_DOWN, .FINGER_UP, .FINGER_MOTION, .FINGER_CANCELED:
			f.type = .TouchUp
			if ev.type == .FINGER_DOWN do f.type = .TouchDown
			if ev.type == .FINGER_MOTION do f.type = .TouchMove
			w, h := window_size_f()
			f.id = i64(ev.tfinger.fingerID)
			f.x, f.y = f64(ev.tfinger.x * w), f64(ev.tfinger.y * h)
			f.dx, f.dy = f64(ev.tfinger.dx * w), f64(ev.tfinger.dy * h)
			f.value = f64(ev.tfinger.pressure)
		case:
			continue
		}
		set_event(vm, e, f)
		return loki.bool_value(true)
	}
	return loki.bool_value(false)
}

@(private)
Event_Fields :: struct {
	type:              Ev,
	key, button:       i64,
	repeat:            bool,
	x, y, dx, dy:      f64,
	text:              string,
	w, h, id, control: i64,
	value:             f64,
}

@(private)
set_event :: proc(vm: ^loki.VM, e: loki.Value, f: Event_Fields) {
	loki.struct_set(e, "type", loki.int_value(i64(f.type)))
	loki.struct_set(e, "key", loki.int_value(f.key))
	loki.struct_set(e, "repeat", loki.bool_value(f.repeat))
	loki.struct_set(e, "button", loki.int_value(f.button))
	loki.struct_set(e, "x", loki.float_value(f.x))
	loki.struct_set(e, "y", loki.float_value(f.y))
	loki.struct_set(e, "dx", loki.float_value(f.dx))
	loki.struct_set(e, "dy", loki.float_value(f.dy))
	loki.struct_set(e, "text", loki.vm_string(vm, f.text))
	loki.struct_set(e, "w", loki.int_value(f.w))
	loki.struct_set(e, "h", loki.int_value(f.h))
	loki.struct_set(e, "id", loki.int_value(f.id))
	loki.struct_set(e, "control", loki.int_value(f.control))
	loki.struct_set(e, "value", loki.float_value(f.value))
}

// ---------------------------------------------------------------------------
// Textures and fonts
// ---------------------------------------------------------------------------

// Converts opaque (non-alpha) surfaces to RGBA32 when running on SDL_GPU so
// 3D shaders sampling the underlying GPUTexture always see alpha = 1.0 instead
// of 0.0 from an XRGB padding byte (JPEG, 24-bit PNG/BMP, PPM, etc.).
@(private)
texture_from_surface :: proc(r: ^SDL.Renderer, surf: ^SDL.Surface) -> ^SDL.Texture {
	if surf == nil do return nil
	if state.gpu != nil && !SDL.ISPIXELFORMAT_ALPHA(surf.format) {
		rgba := SDL.ConvertSurface(surf, .RGBA32)
		if rgba != nil {
			defer SDL.DestroySurface(rgba)
			return SDL.CreateTextureFromSurface(r, rgba)
		}
	}
	return SDL.CreateTextureFromSurface(r, surf)
}

@(private)
load_texture :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	r := renderer_or_raise(vm)
	if r == nil do return {}
	surf := load_image(vm, loki.as_string(a[0]))
	if surf == nil do return load_failed(vm, a[0])
	defer SDL.DestroySurface(surf)
	t := texture_from_surface(r, surf)
	if t == nil do return load_failed(vm, a[0])
	_ = SDL.SetTextureScaleMode(t, .NEAREST) // crisp pixel art by default
	return texture_handle(vm, t)
}

// Adds a texture to the table and makes its script handle.
@(private)
texture_handle :: proc(vm: ^loki.VM, t: ^SDL.Texture) -> loki.Value {
	w, h: f32
	_ = SDL.GetTextureSize(t, &w, &h)
	append(&textures, t)
	v := new_handle(vm, "Texture", len(textures))
	loki.struct_set(v, "w", loki.int_value(i64(w)))
	loki.struct_set(v, "h", loki.int_value(i64(h)))
	return v
}

@(private)
renderer_or_raise :: proc(vm: ^loki.VM) -> ^SDL.Renderer {
	if state.renderer == nil do loki.vm_raise(vm, "no window: call window_open() first")
	return state.renderer
}

@(private)
font :: proc(vm: ^loki.VM, v: loki.Value) -> ^TTF.Font {
	id := handle_id(v)
	if id < 1 || id > len(fonts) || fonts[id - 1] == nil {
		loki.vm_raise(vm, "invalid or freed font")
		return nil
	}
	return fonts[id - 1]
}

@(private)
texture :: proc(vm: ^loki.VM, v: loki.Value) -> ^SDL.Texture {
	id := handle_id(v)
	if id < 1 || id > len(textures) || textures[id - 1] == nil {
		loki.vm_raise(vm, "invalid or freed texture")
		return nil
	}
	return textures[id - 1]
}

// Shapes and draws UTF-8 text with SDL3_ttf (HarfBuzz shaping, so Arabic,
// Hindi, Thai etc. join correctly) in the renderer's current draw color.
@(private)
draw_font_text :: proc(vm: ^loki.VM, fv, sv: loki.Value, x, y: f32, wrap: int) {
	r := renderer_or_raise(vm)
	f := font(vm, fv)
	s := loki.as_string(sv)
	if r == nil || f == nil || state.text_engine == nil || len(s) == 0 do return
	t := TTF.CreateText(state.text_engine, f, raw_data(s), c.size_t(len(s)))
	if t == nil do return
	defer TTF.DestroyText(t)
	cr, cg, cb, ca: u8
	_ = SDL.GetRenderDrawColor(r, &cr, &cg, &cb, &ca)
	_ = TTF.SetTextColor(t, cr, cg, cb, ca)
	if wrap > 0 do _ = TTF.SetTextWrapWidth(t, c.int(wrap))
	_ = TTF.DrawRendererText(t, x, y)
}

@(private)
window_size_f :: proc() -> (f32, f32) {
	w, h: c.int
	if state.window != nil do _ = SDL.GetWindowSize(state.window, &w, &h)
	return f32(w), f32(h)
}
