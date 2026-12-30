// loki:app - the files of a program: its assets, its state and the system.
// Where the first two are: ../mount.odin.
package loki_fs

import "core:os"
import "core:strings"
import loki ".."

APP_MODULE :: `
// loki:app - the files of a program, in three places:
//
//     app.assets   what comes with it: images, sounds, levels. Can only be read
//     app.state    what it saves: settings, high scores, databases
//     app.system   everything else on the computer
//
//     import "loki:app";
//     Texture hero = try load_texture(app.assets.path("hero.png"));
//     try app.state.write_text("save.json", json.encode(game));
//
// Assets are in the folder "assets" next to the script, state in "state". That
// is made when it is first needed, as a copy of assets/skeleton if there is one.
// Names go down with "/" on every system and can't leave their folder. Assets
// are found by their exact name: hero.png isn't Hero.PNG.
import "loki:fs";

class Files {
    string start;       // what all paths here begin with

    // For everything that takes a path: load_texture(app.assets.path("a.png"))
    string path(string name) { return start + name; }

    bool exists(string name) { return app_exists(start + name); }
    binary! read(string name) { return app_read(start + name); }
    string! read_text(string name) {
        binary data = try app_read(start + name);
        if (!is_utf8(data)) return error(.Invalid, start + name + ": not UTF-8 text");
        return string(data);
    }

    // The whole file, and the folders it is in
    void! write(string name, binary data) { return app_write(start + name, data); }
    void! write_text(string name, string text) { return app_write(start + name, binary(text)); }
    void! remove(string name) { return app_remove(start + name); }     // a file, or an empty folder

    // Names that match "levels/*.txt", sorted, to use with the others here. Folders end with "/"
    string[]! list(string pattern = "*") {
        int cut = 0;
        for (int i = 0; i < pattern.len; i++) if (pattern[i] == '/') cut = i + 1;
        string folder = pattern[0:cut];
        string[] names = try app_list(start + folder, pattern[cut:]);
        for (int i = 0; i < names.len; i++) names[i] = folder + names[i];
        return names;
    }

    // A folder or file for loki:fs. The state itself is made if it isn't there yet
    fs.LocalPath! open(string name = "") {
        if (name == "" && start == "state:/") try app_make(start);
        return fs.local(start + name);
    }
}

Files assets = Files{ .start = "assets:/" };
Files state = Files{ .start = "state:/" };
Files system = Files{ .start = "" };

extern bool app_exists(string path);
extern binary! app_read(string path);
extern void! app_write(string path, binary data);
extern void! app_remove(string path);
extern void! app_make(string path);
extern string[]! app_list(string folder, string pattern);
`

@(private)
register_app :: proc(vm: ^loki.VM) {
	loki.vm_add_module(vm, "loki:app", APP_MODULE)
	loki.vm_bind(vm, "app.app_exists", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		_, there := loki.vm_file_stat(vm, loki.as_string(a[0]))
		return loki.bool_value(there)
	})
	loki.vm_bind(vm, "app.app_read", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		path := loki.as_string(a[0])
		if stat, _ := loki.vm_file_stat(vm, path); stat.folder do return is_folder(vm, path)
		data, err := loki.vm_file_read(vm, path)
		if err != nil do return failed(vm, path, err)
		defer delete(data)
		if len(data) > int(max(i32)) do return loki.vm_fail(vm, .Invalid, "%s: can't read more than 2 GB at once", path)
		return loki.vm_binary(vm, data)
	})
	loki.vm_bind(vm, "app.app_write", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		path := loki.as_string(a[0])
		if os.is_directory(path) do return is_folder(vm, path)
		if cut := strings.last_index_any(path, "/\\"); cut > 0 do _ = os.make_directory_all(path[:cut]) // else opening it fails
		if err := os.write_entire_file(path, loki.as_bytes(a[1])); err != nil do return failed(vm, path, err)
		return {}
	})
	loki.vm_bind(vm, "app.app_remove", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		path := loki.as_string(a[0])
		if !os.exists(path) do return failed(vm, path, .Not_Exist)
		if err := os.remove(path); err != nil do return failed(vm, path, err)
		return {}
	})
	// the guard makes the state, as for anything that writes there
	loki.vm_bind(vm, "app.app_make", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value { return {} })
	loki.vm_bind(vm, "app.app_list", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		dir, pattern := loki.as_string(a[0]), loki.as_string(a[1])
		if dir == "" do dir = "."
		if pattern == "" do pattern = "*"
		if _, ok := loki.glob_stars(pattern); !ok do return loki.vm_fail(vm, .Invalid, "bad pattern \"%s\"", pattern)
		out := make([dynamic]loki.Value, context.temp_allocator)
		if _, there := loki.vm_file_stat(vm, dir); !there do return loki.vm_new_slice(vm, "string", out[:]) // a program without assets has none
		entries, err := loki.vm_file_list(vm, dir)
		if err != nil do return failed(vm, dir, err)
		for e in entries {
			if !loki.glob_match(pattern, e.name, nil, false) do continue
			name := e.name
			if e.folder do name = strings.concatenate({name, "/"}, context.temp_allocator)
			append(&out, loki.vm_string(vm, name))
		}
		return loki.vm_new_slice(vm, "string", out[:])
	})
	loki.vm_guard_path(vm, "app.app_exists", .Fs_Stat, 0)
	loki.vm_guard_path(vm, "app.app_read", .Fs_Open, 0)
	loki.vm_guard_path(vm, "app.app_write", .Fs_Mutate, 0)
	loki.vm_guard_path(vm, "app.app_remove", .Fs_Mutate, 0)
	loki.vm_guard_path(vm, "app.app_make", .Fs_Mutate, 0)
	loki.vm_guard_path(vm, "app.app_list", .Fs_Stat, 0)
}
