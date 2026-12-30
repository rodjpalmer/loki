// sdl:desktop - clipboard, message boxes, file dialogs, the window on the
// desktop, displays and system information.
package loki_sdl3

import "base:runtime"
import "core:c"
import "core:strings"
import "core:sync"
import loki ".."
import SDL "vendor:sdl3"

DESKTOP_MODULE :: `
// sdl:desktop - the program's place on the desktop.
//
//     import "sdl:desktop";
//     desktop.set_fullscreen(!desktop.fullscreen());
//     int d = desktop.open_file_dialog("Levels", "lvl;txt", false);
//     ... later, in the event loop:
//     case .Dialog: if (ev.id == d && ev.text != "") load_level_file(ev.text);
//
// File dialogs don't block: they return an id at once, and the choice
// arrives as a Dialog event with that id (Event.text: the paths, one per
// line, or "" if cancelled). Message boxes do block until answered.

enum MessageKind { Info, Warning, Error }

// clipboard (text)
extern string clipboard();
extern void   set_clipboard(string text);
extern bool   has_clipboard();
extern bool   may_use_clipboard();                // false in a bundle that didn't ask, or if the user said no

// message boxes
extern void   message(MessageKind kind, string title, string text);
extern int    ask(MessageKind kind, string title, string text, string[] buttons);  // the button's index, -1 if closed

// file dialogs: patterns like "png;jpg" ("" or "*" for any file)
extern int    open_file_dialog(string filter_name, string patterns, bool many);
extern int    save_file_dialog(string filter_name, string patterns, string default_path);
extern int    folder_dialog(bool many);

// the window
extern void   set_fullscreen(bool on);           // borderless, at the desktop's resolution
extern bool   fullscreen();
extern void   set_window_size(int w, int h);
extern void   set_window_position(int x, int y);
extern void   center_window();
extern void   set_min_size(int w, int h);
extern void   set_resizable(bool on);
extern void   maximize();
extern void   set_opacity(float opacity);         // 0..1
extern void!  set_icon(string image_path);
extern int    pixel_width();                      // the window in pixels: more than window_width()
extern int    pixel_height();                     //   on high-DPI screens

// the display the window is on (or the main one before a window opens)
extern int    display_width();
extern int    display_height();
extern float  display_scale();                    // 1.0, 1.5, 2.0 ... (the desktop's zoom)
extern float  refresh_rate();                     // Hz, 0 if unknown

// system
extern void!  open_url(string url);               // in the default browser (or file manager for file://)
extern string platform();                         // "Windows", "macOS", "Linux", ...
extern string locale();                           // "en_AU", "fr", ... ("" if unknown)
extern int    battery();                          // percent, -1 if unknown or no battery
extern bool   on_battery();
`

// A dialog's result, filled in by SDL's callback (any thread).
@(private)
Dialog_Request :: struct {
	id:      int,
	filters: [1]SDL.DialogFileFilter,
	name:    cstring, // heap copies, kept alive until the callback ran
	pattern: cstring,
	done:    bool,
	result:  string,
}

@(private)
dialog_lock: sync.Mutex
@(private)
dialogs: [dynamic]^Dialog_Request
@(private)
next_dialog: int

@(private)
register_desktop :: proc(vm: ^loki.VM) {
	loki.vm_add_module(vm, "sdl:desktop", DESKTOP_MODULE)

	bind_main(vm, "desktop.clipboard", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !init_sdl() do return loki.vm_string(vm, "")
		text := SDL.GetClipboardText()
		if text == nil do return loki.vm_string(vm, "")
		defer SDL.free(text)
		return loki.vm_string(vm, string(cstring(text)))
	})
	bind_main(vm, "desktop.set_clipboard", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if init_sdl() do _ = SDL.SetClipboardText(cstr(a[0]))
		return {}
	})
	bind_main(vm, "desktop.has_clipboard", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return loki.bool_value(init_sdl() && SDL.HasClipboardText())
	})

	bind_main(vm, "desktop.may_use_clipboard", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return loki.bool_value(loki.vm_allows(vm, {op = .Clipboard}))
	})

	bind_main(vm, "desktop.message", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		_ = SDL.ShowSimpleMessageBox(message_flags(a[0].i), cstr(a[1]), cstr(a[2]), state.window)
		return {}
	})
	bind_main(vm, "desktop.ask", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		labels := strings_of(a[3])
		if len(labels) == 0 do labels = {"OK"}
		buttons := make([]SDL.MessageBoxButtonData, len(labels), context.temp_allocator)
		for l, i in labels {
			buttons[i] = SDL.MessageBoxButtonData{buttonID = c.int(i), text = strings.clone_to_cstring(l, context.temp_allocator)}
		}
		buttons[0].flags = {.RETURNKEY_DEFAULT}
		buttons[len(buttons) - 1].flags += {.ESCAPEKEY_DEFAULT}
		data := SDL.MessageBoxData{
			flags      = message_flags(a[0].i),
			window     = state.window,
			title      = cstr(a[1]),
			message    = cstr(a[2]),
			numbuttons = c.int(len(buttons)),
			buttons    = raw_data(buttons),
		}
		hit: c.int = -1
		if !SDL.ShowMessageBox(data, &hit) do return loki.int_value(-1)
		return loki.int_value(i64(hit))
	})

	bind_main(vm, "desktop.open_file_dialog", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		r := new_dialog(loki.as_string(a[0]), loki.as_string(a[1]))
		SDL.ShowOpenFileDialog(dialog_done, r, state.window, filters_of(r), filter_count(r), nil, a[2].b)
		return loki.int_value(i64(r.id))
	})
	bind_main(vm, "desktop.save_file_dialog", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		r := new_dialog(loki.as_string(a[0]), loki.as_string(a[1]))
		where_: cstring = nil
		if len(loki.as_string(a[2])) > 0 {
			real, ok := loki.vm_path(vm, loki.as_string(a[2]), .Fs_Stat)
			// A locked script can still propose a name
			if name := loki.as_string(a[2]); !ok && vm.root == "" && !strings.contains_any(name, "/\\:") do real, ok = name, true
			if ok && !loki.vm_is_packed(vm, real) do where_ = strings.clone_to_cstring(real, context.temp_allocator)
		}
		SDL.ShowSaveFileDialog(dialog_done, r, state.window, filters_of(r), filter_count(r), where_)
		return loki.int_value(i64(r.id))
	})
	bind_main(vm, "desktop.folder_dialog", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		r := new_dialog("", "")
		SDL.ShowOpenFolderDialog(dialog_done, r, state.window, nil, a[0].b)
		return loki.int_value(i64(r.id))
	})

	bind_main(vm, "desktop.set_fullscreen", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !no_window(vm) do _ = SDL.SetWindowFullscreen(state.window, a[0].b)
		return {}
	})
	bind_main(vm, "desktop.fullscreen", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return loki.bool_value(state.window != nil && .FULLSCREEN in SDL.GetWindowFlags(state.window))
	})
	bind_main(vm, "desktop.set_window_size", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !no_window(vm) do _ = SDL.SetWindowSize(state.window, c.int(a[0].i), c.int(a[1].i))
		return {}
	})
	bind_main(vm, "desktop.set_window_position", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !no_window(vm) do _ = SDL.SetWindowPosition(state.window, c.int(a[0].i), c.int(a[1].i))
		return {}
	})
	bind_main(vm, "desktop.center_window", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !no_window(vm) {
			centred := c.int(SDL.WINDOWPOS_CENTERED_MASK)
			_ = SDL.SetWindowPosition(state.window, centred, centred)
		}
		return {}
	})
	bind_main(vm, "desktop.set_min_size", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !no_window(vm) do _ = SDL.SetWindowMinimumSize(state.window, c.int(a[0].i), c.int(a[1].i))
		return {}
	})
	bind_main(vm, "desktop.set_resizable", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !no_window(vm) do _ = SDL.SetWindowResizable(state.window, a[0].b)
		return {}
	})
	bind_main(vm, "desktop.maximize", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !no_window(vm) do _ = SDL.MaximizeWindow(state.window)
		return {}
	})
	bind_main(vm, "desktop.set_opacity", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !no_window(vm) do _ = SDL.SetWindowOpacity(state.window, clamp(num(a[0]), 0, 1))
		return {}
	})
	bind_main(vm, "desktop.set_icon", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if no_window(vm) do return {}
		surface := load_image(vm, loki.as_string(a[0]))
		if surface == nil do return load_failed(vm, a[0])
		defer SDL.DestroySurface(surface)
		if !SDL.SetWindowIcon(state.window, surface) do return sdl_failed(vm, "can't set the icon")
		return {}
	})
	bind_main(vm, "desktop.pixel_width", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		w, h: c.int
		if state.window != nil do _ = SDL.GetWindowSizeInPixels(state.window, &w, &h)
		return loki.int_value(i64(w))
	})
	bind_main(vm, "desktop.pixel_height", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		w, h: c.int
		if state.window != nil do _ = SDL.GetWindowSizeInPixels(state.window, &w, &h)
		return loki.int_value(i64(h))
	})

	bind_main(vm, "desktop.display_width", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		m := display_mode()
		return loki.int_value(i64(m.w) if m != nil else 0)
	})
	bind_main(vm, "desktop.display_height", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		m := display_mode()
		return loki.int_value(i64(m.h) if m != nil else 0)
	})
	bind_main(vm, "desktop.display_scale", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if state.window != nil do return loki.float_value(f64(SDL.GetWindowDisplayScale(state.window)))
		if !init_sdl() do return loki.float_value(1)
		return loki.float_value(f64(SDL.GetDisplayContentScale(SDL.GetPrimaryDisplay())))
	})
	bind_main(vm, "desktop.refresh_rate", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		m := display_mode()
		return loki.float_value(f64(m.refresh_rate) if m != nil else 0)
	})

	bind_main(vm, "desktop.open_url", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if vm.root != "" { // others start programs
			url := strings.to_lower(loki.as_string(a[0]), context.temp_allocator)
			if !strings.has_prefix(url, "https://") && !strings.has_prefix(url, "http://") do return loki.vm_fail(vm, .Denied, "%s: only web pages can be opened", loki.as_string(a[0]))
		}
		if !SDL.OpenURL(cstr(a[0])) do return sdl_failed(vm, loki.as_string(a[0]))
		return {}
	})
	loki.vm_bind(vm, "desktop.platform", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return loki.vm_string(vm, string(SDL.GetPlatform()))
	})
	loki.vm_bind(vm, "desktop.locale", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		n: c.int
		list := SDL.GetPreferredLocales(&n)
		if list == nil do return loki.vm_string(vm, "")
		defer SDL.free(list)
		if n < 1 || list[0] == nil do return loki.vm_string(vm, "")
		l := list[0]
		if l.country == nil do return loki.vm_string(vm, string(l.language))
		return loki.vm_string(vm, strings.concatenate({string(l.language), "_", string(l.country)}, context.temp_allocator))
	})
	loki.vm_bind(vm, "desktop.battery", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		secs, pct: c.int
		_ = SDL.GetPowerInfo(&secs, &pct)
		return loki.int_value(i64(pct))
	})
	loki.vm_bind(vm, "desktop.on_battery", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		secs, pct: c.int
		return loki.bool_value(SDL.GetPowerInfo(&secs, &pct) == .ON_BATTERY)
	})
	guard_desktop(vm)
}

@(private)
guard_desktop :: proc(vm: ^loki.VM) {
	loki.vm_guard(vm, .Clipboard, -1, "desktop.clipboard", "desktop.set_clipboard", "desktop.has_clipboard")
	loki.vm_guard(vm, .Pick, -1, "desktop.open_file_dialog", "desktop.save_file_dialog", "desktop.folder_dialog")
	loki.vm_guard(vm, .Desktop, 0, "desktop.open_url")
}

@(private)
desktop_shutdown :: proc() {
	sync.mutex_lock(&dialog_lock)
	defer sync.mutex_unlock(&dialog_lock)
	// Requests still open belong to SDL until their callback runs; only
	// finished ones can be freed.
	for r in dialogs {
		if r.done do free_dialog(r)
	}
	delete(dialogs)
	dialogs = nil
}

@(private)
message_flags :: proc(kind: i64) -> SDL.MessageBoxFlags {
	switch kind {
	case 1: return {.WARNING}
	case 2: return {.ERROR}
	}
	return {.INFORMATION}
}

@(private)
display_mode :: proc() -> ^SDL.DisplayMode {
	if !init_sdl() do return nil
	d := SDL.GetDisplayForWindow(state.window) if state.window != nil else SDL.GetPrimaryDisplay()
	return SDL.GetCurrentDisplayMode(d)
}

// --- file dialogs ---------------------------------------------------------------------

@(private)
new_dialog :: proc(name, patterns: string) -> ^Dialog_Request {
	_ = init_sdl()
	r := new(Dialog_Request, runtime.heap_allocator())
	next_dialog += 1
	r.id = next_dialog
	if patterns != "" && patterns != "*" {
		label := name if name != "" else patterns
		r.name = strings.clone_to_cstring(label, runtime.heap_allocator())
		r.pattern = strings.clone_to_cstring(patterns, runtime.heap_allocator())
		r.filters[0] = SDL.DialogFileFilter{name = r.name, pattern = r.pattern}
	}
	sync.mutex_lock(&dialog_lock)
	append(&dialogs, r)
	sync.mutex_unlock(&dialog_lock)
	return r
}

@(private)
filters_of :: proc(r: ^Dialog_Request) -> [^]SDL.DialogFileFilter {
	return raw_data(r.filters[:]) if r.pattern != nil else nil
}

@(private)
filter_count :: proc(r: ^Dialog_Request) -> c.int {
	return 1 if r.pattern != nil else 0
}

// SDL calls this when the dialog closes, maybe on another thread.
@(private)
dialog_done :: proc "c" (userdata: rawptr, filelist: [^]cstring, filter: c.int) {
	context = runtime.default_context()
	r := (^Dialog_Request)(userdata)
	b := strings.builder_make(runtime.heap_allocator())
	if filelist != nil {
		for i := 0; filelist[i] != nil; i += 1 {
			if strings.contains(string(filelist[i]), "\n") do continue // it would look like two
			if strings.builder_len(b) > 0 do strings.write_byte(&b, '\n')
			strings.write_string(&b, string(filelist[i]))
		}
	}
	sync.mutex_lock(&dialog_lock)
	r.result = strings.to_string(b)
	r.done = true
	sync.mutex_unlock(&dialog_lock)
}

// The first finished dialog, if any: its id and result (temp allocator).
@(private)
dialog_take :: proc() -> (id: int, text: string, ok: bool) {
	sync.mutex_lock(&dialog_lock)
	defer sync.mutex_unlock(&dialog_lock)
	for r, i in dialogs {
		if !r.done do continue
		id, text, ok = r.id, strings.clone(r.result, context.temp_allocator), true
		free_dialog(r)
		ordered_remove(&dialogs, i)
		return
	}
	return
}

@(private)
free_dialog :: proc(r: ^Dialog_Request) {
	delete(r.name, runtime.heap_allocator())
	delete(r.pattern, runtime.heap_allocator())
	delete(r.result, runtime.heap_allocator())
	free(r, runtime.heap_allocator())
}
