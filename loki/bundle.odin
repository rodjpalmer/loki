// A program as one file, critter.fenrir: a zip with
//
//     fenrir.toml          format = 1, main = "critter.loki", id = "rod.critter"
//     meta.toml            the one of the program, if it has one
//     scripts/             the script and what it imports
//     collections/std/     the same for import collections
//     assets/              read from here while it runs (pack.odin)
//
// It has the source and not bytecode: the VM trusts bytecode, so a changed one could
// break out of the bastion. `loki` makes and runs these (tools/loki/bundle.odin).
package loki

import "core:archive/zip"
import "core:fmt"
import "core:mem"
import "core:os"
import "core:slice"
import "core:strings"
import "core:unicode/utf8"

BUNDLE_SUFFIX :: ".fenrir"
BUNDLE_FORMAT :: 1
BUNDLE_FILE   :: "fenrir.toml"

@(private) BUNDLE_SCRIPT_MAX :: 32 << 20 // bytes of one script

// A program in memory. loki-tp has one too in what it makes.
Bundle :: struct {
	entry:       string,
	id:          string,            // names the folder for its state
	meta:        string,            // the text of its meta.toml, or "". Only from a file
	collections: map[string]string, // collection name -> virtual dir, "@std"
	files:       map[string]string, // path -> source text: "critter.loki", "@std/vec2.loki"
}

bundle_destroy :: proc(b: ^Bundle, allocator := context.allocator) {
	delete(b.entry, allocator)
	delete(b.id, allocator)
	delete(b.meta, allocator)
	for k, v in b.collections {
		delete(k, allocator)
		delete(v, allocator)
	}
	delete(b.collections)
	for k, v in b.files {
		delete(k, allocator)
		delete(v, allocator)
	}
	delete(b.files)
	b^ = {}
}

// Writes a bundle. meta: the text of its meta.toml, or "". assets: a folder, or "".
bundle_write :: proc(path: string, b: ^Bundle, meta, assets: string) -> (asset_count: int, err: string) {
	if !bundle_id_ok(b.id) do return 0, fmt.tprintf("the id \"%s\" can't be the name of a folder", b.id)
	zw: zip.Writer
	if e := zip.create(&zw, path, {deterministic = true}); e != nil do return 0, fmt.tprintf("can't write %s: %v", path, e)
	defer zip.close(&zw) // leaves nothing behind without the commit

	add :: proc(zw: ^zip.Writer, name: string, data: []u8) -> (err: string) {
		if e := zip.write_entry(zw, name, data); e != nil do return fmt.tprintf("can't pack %s: %v", name, e)
		return ""
	}
	quoted :: proc(s: string) -> string {
		a, _ := strings.replace_all(s, "\\", "\\\\", context.temp_allocator)
		out, _ := strings.replace_all(a, "\"", "\\\"", context.temp_allocator)
		return out
	}
	about := fmt.tprintf("format = %d\nmain = \"%s\"\nid = \"%s\"\n", BUNDLE_FORMAT, quoted(b.entry), quoted(b.id))
	if err = add(&zw, BUNDLE_FILE, transmute([]u8)about); err != "" do return
	if meta != "" {
		if err = add(&zw, META_FILE, transmute([]u8)meta); err != "" do return
	}
	names, _ := slice.map_keys(b.files, context.temp_allocator)
	slice.sort(names)
	for name in names {
		if err = bundle_name_ok(name); err != "" do return
		in_zip := strings.concatenate({"collections/", name[1:]} if name[0] == '@' else {"scripts/", name}, context.temp_allocator)
		if err = add(&zw, in_zip, transmute([]u8)b.files[name]); err != "" do return
	}
	if assets != "" && os.is_directory(assets) {
		if asset_count, err = bundle_assets(&zw, assets, "assets"); err != "" do return
	}
	if e := zip.commit(&zw); e != nil do return 0, fmt.tprintf("can't write %s: %v", path, e)
	return
}

// Only the assets, for a program that has them in itself (loki-tp).
assets_write :: proc(path, assets: string) -> (count: int, err: string) {
	zw: zip.Writer
	if e := zip.create(&zw, path, {deterministic = true}); e != nil do return 0, fmt.tprintf("can't write %s: %v", path, e)
	defer zip.close(&zw)
	if count, err = bundle_assets(&zw, assets, "assets"); err != "" do return
	if e := zip.commit(&zw); e != nil do return 0, fmt.tprintf("can't write %s: %v", path, e)
	return
}

// Where a program with this id keeps its things on the computer of a user: "" if there is no such place.
program_folder :: proc(id: string) -> string {
	dir, err := os.user_data_dir(context.temp_allocator)
	if err != nil do return ""
	return fmt.tprintf("%s/loki/%s", dir, id)
}

@(private="file")
bundle_assets :: proc(zw: ^zip.Writer, dir, name: string) -> (count: int, err: string) {
	entries, rerr := os.read_all_directory_by_path(dir, context.temp_allocator)
	if rerr != nil do return 0, fmt.tprintf("can't read %s", dir)
	slice.sort_by(entries, proc(x, y: os.File_Info) -> bool { return x.name < y.name })
	for e in entries {
		switch e.name { // of the system, not of the program
		case ".DS_Store", "Thumbs.db", "desktop.ini": continue
		}
		from := strings.concatenate({dir, "/", e.name}, context.temp_allocator)
		to := strings.concatenate({name, "/", e.name}, context.temp_allocator)
		if err = bundle_name_ok(to); err != "" do return
		#partial switch e.type {
		case .Directory:
			n: int
			if n, err = bundle_assets(zw, from, to); err != "" do return
			count += n
		case .Regular:
			if e.size > i64(PACK_FILE_MAX) do return 0, fmt.tprintf("%s is too big: an asset can have 2 GB", from)
			data, ferr := os.read_entire_file(from, context.allocator)
			if ferr != nil do return 0, fmt.tprintf("can't read %s", from)
			defer delete(data)
			if werr := zip.write_entry(zw, to, data); werr != nil do return 0, fmt.tprintf("can't pack %s: %v", from, werr)
			count += 1
		case:
			return 0, fmt.tprintf("%s is a link: put the file itself there", from)
		}
	}
	return
}

// A name that every system can have, and that stays where it is.
@(private="file")
bundle_name_ok :: proc(name: string) -> (err: string) {
	shown, ok := jail_clean("/", name)
	if ok && shown[1:] == name && utf8.valid_string(name) do return ""
	return fmt.tprintf("\"%s\" can't go in a bundle: not every system can have a file with that name", name)
}

bundle_id_ok :: proc(id: string) -> bool {
	return id != "" && len(id) <= 100 && id[0] != '.' && !strings.contains_any(id, "/\\*?\"<>|") && utf8.valid_string(id) && bundle_name_ok(id) == ""
}

// Reads a bundle. The pack has its assets, for vm_set_app_pack: close it after that.
bundle_open :: proc(path: string, allocator := context.allocator) -> (b: Bundle, pack: ^Pack, err: string) {
	if !os.is_file(path) do return {}, nil, fmt.tprintf("can't read %s", path)
	perr: zip.Error
	pack, perr = pack_open(path)
	if perr != nil do return {}, nil, fmt.tprintf("%s is not a bundle, or it is damaged", path)
	return bundle_of(pack, path, allocator)
}

// The same for one in memory, which has to stay there as long as the pack. name: for messages.
bundle_open_bytes :: proc(name: string, data: []u8, allocator := context.allocator) -> (b: Bundle, pack: ^Pack, err: string) {
	perr: zip.Error
	pack, perr = pack_open_bytes(data)
	if perr != nil do return {}, nil, fmt.tprintf("%s is not a bundle, or it is damaged", name)
	return bundle_of(pack, name, allocator)
}

@(private="file")
bundle_of :: proc(from: ^Pack, path: string, allocator: mem.Allocator) -> (b: Bundle, pack: ^Pack, err: string) {
	no_libraries_from_cwd() // a double click starts in its folder, where an SDL3.dll could lie next to it
	if err = bundle_read(&b, from, path, allocator); err != "" {
		pack_close(from)
		bundle_destroy(&b, allocator)
		return {}, nil, err
	}
	return b, from, ""
}

@(private="file")
bundle_read :: proc(b: ^Bundle, pack: ^Pack, path: string, allocator: mem.Allocator) -> (err: string) {
	b.files = make(map[string]string, 16, allocator)
	b.collections = make(map[string]string, 4, allocator)
	about: string
	data := make([dynamic]u8, context.allocator)
	defer delete(data)
	it := zip.iterator_create(&pack.r)
	defer zip.iterator_destroy(&it)
	for fi in zip.iterate(&it) {
		if fi.type != .Regular do continue
		name := ""
		switch {
		case fi.path == BUNDLE_FILE, fi.path == META_FILE:
		case strings.has_prefix(fi.path, "scripts/"):
			name = fi.path[len("scripts/"):]
			if strings.has_prefix(name, "@") do name = "" // it would be one of a collection
		case strings.has_prefix(fi.path, "collections/"):
			name = strings.concatenate({"@", fi.path[len("collections/"):]}, context.temp_allocator)
		case: continue
		}
		if fi.path != BUNDLE_FILE && fi.path != META_FILE && (name == "" || bundle_name_ok(name) != "") do continue
		if fi.size > BUNDLE_SCRIPT_MAX do return fmt.tprintf("%s: %s is too big", path, fi.path)
		if e := zip.extract_current(&it, &data); e != nil do return fmt.tprintf("%s is damaged: can't read %s", path, fi.path)
		if len(data) > BUNDLE_SCRIPT_MAX do return fmt.tprintf("%s: %s is too big", path, fi.path)
		if fi.path == META_FILE {
			if b.meta == "" do b.meta = strings.clone(string(data[:]), allocator)
			continue
		}
		if name == "" {
			about = strings.clone(string(data[:]), context.temp_allocator)
			continue
		}
		if name in b.files do continue
		b.files[strings.clone(name, allocator)] = strings.clone(string(data[:]), allocator)
		if cut := strings.index_byte(name, '/'); name[0] == '@' && cut > 1 && !(name[1:cut] in b.collections) {
			b.collections[strings.clone(name[1:cut], allocator)] = strings.clone(name[:cut], allocator)
		}
	}
	if _, e := zip.iterator_error(&it); e != nil do return fmt.tprintf("%s is damaged", path)
	if about == "" do return fmt.tprintf("%s is not a bundle: it has no %s", path, BUNDLE_FILE)

	root, terr := toml_table(about)
	if terr != "" do return fmt.tprintf("%s: %s: %s", path, BUNDLE_FILE, terr)
	format := find_key(&root, "format")
	if format == nil || format.type != .Int do return fmt.tprintf("%s is not a bundle: no format in %s", path, BUNDLE_FILE)
	if format.i != BUNDLE_FORMAT do return fmt.tprintf("%s needs a newer loki", path)
	main, id := find_key(&root, "main"), find_key(&root, "id")
	if main == nil || main.type != .Str || !(main.s in b.files) do return fmt.tprintf("%s has no main script", path)
	if id == nil || id.type != .Str || !bundle_id_ok(id.s) do return fmt.tprintf("%s: a wrong id in %s", path, BUNDLE_FILE)
	b.entry = strings.clone(main.s, allocator)
	b.id = strings.clone(id.s, allocator)
	return ""
}

@(private="file")
active_bundle: ^Bundle

// Loads the program of a bundle. Its scripts only come from there, never from the disk.
vm_load_bundle :: proc(vm: ^VM, b: ^Bundle, run_init := true) -> bool {
	for k, v in b.collections do vm_add_collection(vm, k, v)
	active_bundle = b
	prev_reader := vm.read_file
	vm.read_file = proc(path: string, allocator: mem.Allocator) -> (string, bool) {
		if active_bundle == nil do return "", false
		norm := path_norm(path)
		defer delete(norm)
		src, ok := active_bundle.files[norm]
		if !ok do src, ok = active_bundle.files[path]
		return strings.clone(src, allocator) if ok else "", ok
	}
	defer {
		vm.read_file = prev_reader
		active_bundle = nil
	}
	entry_src, ok := b.files[b.entry]
	if !ok {
		set_error(vm, "bundle: missing entry script")
		return false
	}
	return vm_load(vm, entry_src, b.entry, run_init = run_init)
}
