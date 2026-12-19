// sdl:input - more mouse, keyboard and touch than the global basics.
package loki_sdl3

import "core:c"
import loki ".."
import SDL "vendor:sdl3"

INPUT_MODULE :: `
// sdl:input - mouse modes, cursors, keyboard names and modifiers, touch.
//
//     import "sdl:input";
//     input.set_relative_mouse(true);         // FPS-style mouse look: read Event.dx/dy
//     if (input.shift()) speed *= 2;
//
// Positions are in window pixels.

enum Cursor {
    Default, Text, Wait, Crosshair, Progress, ResizeNWSE, ResizeNESW, ResizeEW, ResizeNS,
    Move, NotAllowed, Pointer,
}

// mouse
extern void   set_relative_mouse(bool on);   // hide and lock the cursor; motion keeps coming in dx/dy
extern bool   relative_mouse();
extern void   warp_mouse(float x, float y);
extern void   set_cursor(Cursor c);
extern bool   capture_mouse(bool on);        // keep mouse events while dragging outside the window

// keyboard
extern bool   shift();
extern bool   ctrl();
extern bool   alt();
extern bool   gui();                         // the Windows / Command key
extern string key_name(Key k);               // the key's name on this keyboard layout: "Q" on AZERTY for Key.A
extern void   text_area(float x, float y, float w, float h);   // where IME candidate windows appear

// touch: the fingers on the screen now (also reported as Touch* events)
extern int    touch_count();
extern float  touch_x(int i);
extern float  touch_y(int i);
extern float  touch_pressure(int i);
`

@(private)
cursors: [SDL.SystemCursor]^SDL.Cursor

@(private)
register_input :: proc(vm: ^loki.VM) {
	loki.vm_add_module(vm, "sdl:input", INPUT_MODULE)

	bind_main(vm, "input.set_relative_mouse", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !no_window(vm) do _ = SDL.SetWindowRelativeMouseMode(state.window, a[0].b)
		return {}
	})
	bind_main(vm, "input.relative_mouse", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return loki.bool_value(state.window != nil && SDL.GetWindowRelativeMouseMode(state.window))
	})
	bind_main(vm, "input.warp_mouse", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !no_window(vm) do SDL.WarpMouseInWindow(state.window, num(a[0]), num(a[1]))
		return {}
	})
	bind_main(vm, "input.set_cursor", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		i := a[0].i
		if i < 0 || i > i64(SDL.SystemCursor.POINTER) do return {}
		id := SDL.SystemCursor(i)
		if cursors[id] == nil do cursors[id] = SDL.CreateSystemCursor(id)
		if cursors[id] != nil do _ = SDL.SetCursor(cursors[id])
		return {}
	})
	bind_main(vm, "input.capture_mouse", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return loki.bool_value(SDL.CaptureMouse(a[0].b))
	})

	bind_main(vm, "input.shift", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return loki.bool_value(SDL.GetModState() & SDL.KMOD_SHIFT != {})
	})
	bind_main(vm, "input.ctrl", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return loki.bool_value(SDL.GetModState() & SDL.KMOD_CTRL != {})
	})
	bind_main(vm, "input.alt", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return loki.bool_value(SDL.GetModState() & SDL.KMOD_ALT != {})
	})
	bind_main(vm, "input.gui", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return loki.bool_value(SDL.GetModState() & SDL.KMOD_GUI != {})
	})
	bind_main(vm, "input.key_name", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		key := SDL.GetKeyFromScancode(SDL.Scancode(a[0].i), {}, false)
		return loki.vm_string(vm, string(SDL.GetKeyName(key)))
	})
	bind_main(vm, "input.text_area", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if no_window(vm) do return {}
		r := SDL.Rect{c.int(num(a[0])), c.int(num(a[1])), c.int(num(a[2])), c.int(num(a[3]))}
		_ = SDL.SetTextInputArea(state.window, &r, 0)
		return {}
	})

	bind_main(vm, "input.touch_count", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return loki.int_value(i64(len(touch_fingers())))
	})
	bind_main(vm, "input.touch_x", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		f, ok := touch_finger(a[0].i)
		w, _ := window_size_f()
		return loki.float_value(f64(f.x * w) if ok else 0)
	})
	bind_main(vm, "input.touch_y", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		f, ok := touch_finger(a[0].i)
		_, h := window_size_f()
		return loki.float_value(f64(f.y * h) if ok else 0)
	})
	bind_main(vm, "input.touch_pressure", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		f, ok := touch_finger(a[0].i)
		return loki.float_value(f64(f.pressure) if ok else 0)
	})
}

@(private)
input_shutdown :: proc() {
	for &cur in cursors {
		if cur != nil do SDL.DestroyCursor(cur)
		cur = nil
	}
}

// Every finger on every touch device (temp allocator).
@(private)
touch_fingers :: proc() -> []SDL.Finger {
	out := make([dynamic]SDL.Finger, context.temp_allocator)
	if !state.sdl_ok do return out[:]
	n: c.int
	devices := SDL.GetTouchDevices(&n)
	if devices == nil do return out[:]
	defer SDL.free(devices)
	for d in devices[:n] {
		count: c.int
		fingers := SDL.GetTouchFingers(d, &count)
		if fingers == nil do continue
		for f in fingers[:count] do append(&out, f^)
		SDL.free(fingers)
	}
	return out[:]
}

@(private)
touch_finger :: proc(i: i64) -> (SDL.Finger, bool) {
	fs := touch_fingers()
	if i < 0 || i >= i64(len(fs)) do return {}, false
	return fs[i], true
}
