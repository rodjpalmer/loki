// loki/sdl3: SDL3 for Loki scripts, built on Odin's vendor:sdl3,
// vendor:sdl3/image and vendor:sdl3/ttf.
//
//     vm := loki.vm_create()
//     loki_sdl3.register(vm)        // before loki.vm_load
//     defer loki_sdl3.shutdown()
//
// Scripts get two kinds of API:
//
//   * Global, no import needed (core.odin): the window, events, keyboard and
//     mouse basics, 2D drawing, textures, fonts and simple sounds.
//   * Modules, imported by name (registered in memory, nothing on disk):
//
//         import "sdl:input";     mouse modes, cursors, touch, key names, modifiers
//         import "sdl:gamepad";   gamepads: buttons, sticks, triggers, rumble, LEDs
//         import "sdl:audio";     mixing: voices with volume, pitch, pan, looping, fades
//         import "sdl:desktop";   clipboard, message boxes, file dialogs, fullscreen, displays
//         import "sdl:files";     read and write files, folders, the user's save folder
//         import "sdl:gpu";       the GPU: shaders (SPIR-V), pipelines, buffers, render targets
//         import "sdl:g3d";       3D on top of sdl:gpu: meshes, camera, lights, materials
//         import "sdl:textures";  textures from the recipes of loki:texture
//         import "sdl:effects";   dust, rain and sparks in 3D; bloom and grading over a finished picture
//
// 3D needs window_open_3d(): it creates an SDL_GPU device (Vulkan, with
// SPIR-V shaders) and runs the 2D renderer on the same device, so 2D drawing,
// text and the HUD work exactly as with window_open(), drawn over the 3D.
//
// Files: sdl3.odin (this: setup and the host API), core.odin, input.odin,
// gamepad.odin, audio.odin, desktop.odin, files.odin, gpu.odin, g3d.odin,
// effects.odin.
package loki_sdl3

import "core:c"
import "core:strings"
import loki ".."
import SDL "vendor:sdl3"
import IMG "vendor:sdl3/image"
import TTF "vendor:sdl3/ttf"

// ---------------------------------------------------------------------------
// Host API (Odin)
// ---------------------------------------------------------------------------

// Adds every declaration and native. Call before loki.vm_load.
register :: proc(vm: ^loki.VM) {
	register_core(vm)
	register_input(vm)
	register_gamepad(vm)
	register_audio(vm)
	register_desktop(vm)
	register_files(vm)
	register_gpu(vm)
	register_g3d(vm)
	register_effects(vm)
	for name in ([]string{"load_font", "load_texture", "load_sound", "audio.load", "desktop.set_icon", "gpu.load_shader", "g3d.load_obj", "g3d.load_gltf", "g3d.load_gltf_mesh"}) {
		loki.vm_guard_path(vm, name, .Fs_Open, 0)
	}
}

// Frees everything the scripts created, closes the window and shuts SDL
// down. Safe to call when no window was opened.
shutdown :: proc() {
	close_window() // GPU objects, textures, the renderer, the device
	core_shutdown()
	audio_shutdown()
	gamepad_shutdown()
	input_shutdown()
	desktop_shutdown()
	if state.ttf_ok do TTF.Quit()
	if state.sdl_ok do SDL.Quit()
	state = {}
}

// True while a window is open (handy for host main loops).
window_is_open :: proc() -> bool { return state.window != nil }

// The SDL objects behind the script API, for hosts that draw with SDL
// themselves next to their scripts. Nil until a script opens a window;
// gpu_device is nil unless it used window_open_3d.
window     :: proc() -> ^SDL.Window    { return state.window }
renderer   :: proc() -> ^SDL.Renderer  { return state.renderer }
gpu_device :: proc() -> ^SDL.GPUDevice { return state.gpu }

// Opens the window from Odin instead of from the script (the script's
// window_open() then returns true at once). With gpu = true it is a 3D window.
open_window :: proc(title: string, w, h: int, gpu := false) -> bool {
	return create_window(strings.clone_to_cstring(title, context.temp_allocator), c.int(w), c.int(h), gpu)
}

// Reads a whole file with SDL (e.g. a script, for hot reload). The result
// is allocated with `allocator`.
load_text_file :: proc(path: string, allocator := context.allocator) -> (text: string, ok: bool) {
	size: uint
	data := SDL.LoadFile(strings.clone_to_cstring(path, context.temp_allocator), &size)
	if data == nil do return "", false
	defer SDL.free(data)
	bytes := ([^]u8)(data)[:size]
	return strings.clone(string(bytes), allocator), true
}

// Last-modified time of a file, or 0 if it can't be read (for hot reload).
file_modified :: proc(path: string) -> i64 {
	info: SDL.PathInfo
	if !SDL.GetPathInfo(strings.clone_to_cstring(path, context.temp_allocator), &info) do return 0
	return i64(info.modify_time)
}

// ---------------------------------------------------------------------------
// Shared state
// ---------------------------------------------------------------------------

@(private)
State :: struct {
	sdl_ok:      bool,           // SDL_Init(VIDEO) done
	window:      ^SDL.Window,
	renderer:    ^SDL.Renderer,
	gpu:         ^SDL.GPUDevice, // window_open_3d only
	ttf_ok:      bool,
	text_engine: ^TTF.TextEngine,
	start_ticks: u64,
}

@(private)
state: State

// Starts SDL's subsystems once: video (required), gamepads and audio
// (optional: a machine without them still gets a window).
@(private)
init_sdl :: proc() -> bool {
	if state.sdl_ok do return true
	if !SDL.Init(SDL.INIT_VIDEO) do return false
	state.sdl_ok = true
	state.start_ticks = SDL.GetTicks()
	_ = SDL.InitSubSystem(SDL.INIT_GAMEPAD)
	audio_init() // opens the playback device, if there is one
	return true
}

@(private)
create_window :: proc(title: cstring, w, h: c.int, gpu: bool) -> bool {
	if state.window != nil do return true
	if !init_sdl() do return false
	state.window = SDL.CreateWindow(title, w, h, {.RESIZABLE})
	if state.window == nil do return false

	if gpu {
		// SPIR-V shaders: the Vulkan backend. The 2D renderer runs on the
		// same device, so 2D and 3D share the window.
		state.gpu = SDL.CreateGPUDevice({.SPIRV}, false, nil)
		if state.gpu != nil {
			state.renderer = SDL.CreateGPURenderer(state.gpu, state.window)
			if state.renderer == nil {
				SDL.DestroyGPUDevice(state.gpu)
				state.gpu = nil
			}
		}
		if state.renderer == nil {
			SDL.DestroyWindow(state.window)
			state.window = nil
			return false
		}
		gpu_on_open()
	} else {
		state.renderer = SDL.CreateRenderer(state.window, nil)
		if state.renderer == nil {
			SDL.DestroyWindow(state.window)
			state.window = nil
			return false
		}
	}

	_ = SDL.SetRenderVSync(state.renderer, 1)
	_ = SDL.SetRenderDrawBlendMode(state.renderer, SDL.BLENDMODE_BLEND)
	// Font rendering is optional: without SDL3_ttf the rest still works.
	if !state.ttf_ok do state.ttf_ok = TTF.Init()
	if state.ttf_ok do state.text_engine = TTF.CreateRendererTextEngine(state.renderer)
	return true
}

Native_Resource_Stats :: struct {
	meshes_used:  int,
	copies_used:  int,
	textures_used:int,
	buffers_used: int,
}

native_resource_stats :: proc() -> Native_Resource_Stats {
	out := Native_Resource_Stats{}
	for m in g3d.meshes {
		if m.used do out.meshes_used += 1
	}
	for c in g3d.copies {
		if c.buf != 0 do out.copies_used += 1
	}
	for t in textures {
		if t != nil do out.textures_used += 1
	}
	for b in gpu.buffers {
		if b.buf != nil do out.buffers_used += 1
	}
	return out
}

// Releases what was made on the window in reverse order: GPU objects and
// render targets, then textures, the renderer that made them, the device.
@(private)
close_window :: proc() {
	if state.gpu != nil do gpu_on_close()
	core_release_textures()
	if state.text_engine != nil do TTF.DestroyRendererTextEngine(state.text_engine)
	state.text_engine = nil
	if state.renderer != nil do SDL.DestroyRenderer(state.renderer)
	state.renderer = nil
	if state.gpu != nil do SDL.DestroyGPUDevice(state.gpu)
	state.gpu = nil
	if state.window != nil do SDL.DestroyWindow(state.window)
	state.window = nil
}

// The script's Error for something SDL couldn't do; SDL says why.
@(private)
sdl_failed :: proc(vm: ^loki.VM, what: string) -> loki.Value {
	return loki.vm_fail(vm, .Failed, "%s: %s", what, string(SDL.GetError()))
}

// The same for a file or folder that has to exist.
@(private)
load_failed :: proc(vm: ^loki.VM, path: loki.Value) -> loki.Value {
	why := string(SDL.GetError())
	if _, there := loki.vm_file_stat(vm, loki.as_string(path)); !there do return loki.vm_fail(vm, .NotFound, "%s: doesn't exist", loki.as_string(path))
	return loki.vm_fail(vm, .Failed, "%s: %s", loki.as_string(path), why)
}

// A file to read with SDL, also one of packed assets. nil: load_failed knows why.
@(private)
open_io :: proc(vm: ^loki.VM, path: string) -> ^SDL.IOStream {
	if !loki.vm_is_packed(vm, path) do return SDL.IOFromFile(strings.clone_to_cstring(path, context.temp_allocator), "rb")
	data, err := loki.vm_file_read(vm, path)
	if err != nil {
		_ = SDL.SetError("damaged where it is packed")
		return nil
	}
	defer delete(data)
	io := SDL.IOFromDynamicMem() // has its own copy, for as long as a font needs it
	if io == nil do return nil
	if SDL.WriteIO(io, raw_data(data), uint(len(data))) != uint(len(data)) || SDL.SeekIO(io, 0, .SEEK_SET) != 0 {
		_ = SDL.CloseIO(io)
		return nil
	}
	return io
}

// SDL.LoadFile for the same. Free it with SDL.free.
@(private)
load_file :: proc(vm: ^loki.VM, path: loki.Value) -> []u8 {
	io := open_io(vm, loki.as_string(path))
	if io == nil do return nil
	size: uint
	data := SDL.LoadFile_IO(io, &size, true)
	return ([^]u8)(data)[:size] if data != nil else nil
}

@(private)
load_image :: proc(vm: ^loki.VM, path: string) -> ^SDL.Surface {
	io := open_io(vm, path)
	if io == nil do return nil
	type := path[strings.last_index_byte(path, '.') + 1:] // some formats can't be told from the data
	return IMG.LoadTyped_IO(io, true, strings.clone_to_cstring(type, context.temp_allocator))
}

// Window, input, drawing, texture and sound natives use SDL state that
// belongs to the main thread, so spawned functions may not call them.
@(private)
bind_main :: proc(vm: ^loki.VM, name: string, p: loki.Native_Proc) {
	loki.vm_bind(vm, name, p, thread_safe = false)
}

// ---------------------------------------------------------------------------
// Value helpers for natives
// ---------------------------------------------------------------------------

@(private)
cstr :: proc(v: loki.Value) -> cstring {
	return strings.clone_to_cstring(loki.as_string(v), context.temp_allocator)
}

@(private)
byte_of :: proc(v: loki.Value) -> u8 {
	return u8(clamp(loki.as_int(v), 0, 255))
}

@(private)
num :: proc(v: loki.Value) -> f32 {
	return f32(loki.as_float(v))
}

@(private)
frect :: proc(x, y, w, h: loki.Value) -> SDL.FRect {
	return SDL.FRect{num(x), num(y), num(w), num(h)}
}

// Fields of a script struct, by name (0 / false / null when missing).
@(private)
field :: proc(v: loki.Value, name: string) -> loki.Value {
	x, _ := loki.struct_field(v, name)
	return x
}
@(private) field_f :: proc(v: loki.Value, name: string) -> f32  { return f32(loki.as_float(field(v, name))) }
@(private) field_i :: proc(v: loki.Value, name: string) -> int  { return int(loki.as_int(field(v, name))) }
@(private) field_b :: proc(v: loki.Value, name: string) -> bool { return loki.as_bool(field(v, name)) }

// Handles are script structs with an `int id`: index + 1 into a table.
@(private)
handle_id :: proc(v: loki.Value) -> int {
	return field_i(v, "id")
}

@(private)
new_handle :: proc(vm: ^loki.VM, type_name: string, id: int) -> loki.Value {
	v := loki.vm_new_struct(vm, type_name)
	loki.struct_set(v, "id", loki.int_value(i64(id)))
	return v
}

// The numbers of a float[] or int[] (temp allocator).
@(private)
floats_of :: proc(v: loki.Value) -> []f32 {
	items := loki.as_slice(v)
	out := make([]f32, len(items), context.temp_allocator)
	for x, i in items do out[i] = f32(loki.as_float(x))
	return out
}

@(private)
u32s_of :: proc(v: loki.Value) -> []u32 {
	items := loki.as_slice(v)
	out := make([]u32, len(items), context.temp_allocator)
	for x, i in items do out[i] = u32(max(loki.as_int(x), 0))
	return out
}

@(private)
strings_of :: proc(v: loki.Value) -> []string {
	items := loki.as_slice(v)
	out := make([]string, len(items), context.temp_allocator)
	for x, i in items do out[i] = loki.as_string(x)
	return out
}

@(private)
new_string_slice :: proc(vm: ^loki.VM, items: []string) -> loki.Value {
	vals := make([]loki.Value, len(items), context.temp_allocator)
	for s, i in items do vals[i] = loki.vm_string(vm, s)
	return loki.vm_new_slice(vm, "string", vals)
}

@(private)
new_float_slice :: proc(vm: ^loki.VM, items: []f32) -> loki.Value {
	vals := make([]loki.Value, len(items), context.temp_allocator)
	for f, i in items do vals[i] = loki.float_value(f64(f))
	return loki.vm_new_slice(vm, "float", vals)
}

@(private)
no_window :: proc(vm: ^loki.VM) -> bool {
	if state.window == nil {
		loki.vm_raise(vm, "no window: call window_open() first")
		return true
	}
	return false
}
