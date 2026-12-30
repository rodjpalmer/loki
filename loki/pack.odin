// The assets of a program that are packed in a zip file, and reading files that may
// be in there.
//
// With vm_set_app_pack, vm_path gives "assets:/hero.png" for a packed file instead of a
// real path. So every native that reads a file does that with vm_file_read,
// vm_file_stat and vm_file_list, which know both kinds. One that opens the path itself
// finds nothing there. Nothing can write to such a path: vm_path refuses.
package loki

import "base:runtime"
import "core:archive"
import "core:archive/zip"
import "core:os"
import "core:slice"
import "core:strings"
import "core:sync"
import "core:time"

// The most that one packed file may hold.
PACK_FILE_MAX :: int(max(i32))

// An open zip file. Several VMs, also on other threads, can share it.
Pack :: struct {
	refs:  int,
	r:     zip.Reader,
	items: map[string]Pack_Item, // by the path that scripts see: "/levels/1.txt", and "/"
	// The last file that was read in pieces, as each piece would unpack it again
	lock:  sync.Mutex,
	last:  string, // in items
	bytes: []u8,
	kept:  map[string][]u8, // vm_file_keep
}

@(private)
Pack_Item :: struct {
	stat:   File_Stat,
	handle: archive.Handle,
	names:  [dynamic]string, // what is in a folder, sorted
}

File_Stat :: struct {
	folder:   bool,
	size:     i64,
	modified: i64, // ns since 1970
}

File_Name :: struct {
	name:   string,
	folder: bool,
	link:   bool, // or anything else that isn't a plain file
}

// Opens a zip file. Its assets are what is in `folder` ("assets"; "": all of it).
// Free it with pack_close, also after a VM got it.
pack_open :: proc(path: string, folder := "assets") -> (pack: ^Pack, err: zip.Error) {
	context.allocator = runtime.heap_allocator()
	p := new(Pack)
	if e := zip.open(&p.r, path, {max_output_size = PACK_FILE_MAX}); e != nil {
		free(p)
		return nil, e
	}
	pack_index(p, folder)
	return p, nil
}

// The same for one in memory, which has to stay there.
pack_open_bytes :: proc(data: []u8, folder := "assets") -> (pack: ^Pack, err: zip.Error) {
	context.allocator = runtime.heap_allocator()
	p := new(Pack)
	if e := zip.open(&p.r, data, {max_output_size = PACK_FILE_MAX}); e != nil {
		free(p)
		return nil, e
	}
	pack_index(p, folder)
	return p, nil
}

pack_close :: proc(p: ^Pack) {
	if p == nil || sync.atomic_sub(&p.refs, 1) > 1 do return
	context.allocator = runtime.heap_allocator()
	for key, item in p.items {
		delete(item.names)
		delete(key)
	}
	delete(p.items)
	delete(p.bytes)
	for _, data in p.kept do delete(data)
	delete(p.kept)
	zip.close(&p.r)
	free(p)
}

// Gives the VM the assets in `pack`, and a folder for its state.
vm_set_app_pack :: proc(vm: ^VM, pack: ^Pack, state: string) {
	vm_set_app(vm, "", state)
	vm.pack = pack_retain(pack)
}

@(private)
pack_retain :: proc(p: ^Pack) -> ^Pack {
	if p != nil do sync.atomic_add(&p.refs, 1)
	return p
}

@(private="file")
pack_index :: proc(p: ^Pack, folder: string) {
	p.refs = 1
	p.items[strings.clone("/")] = {stat = {folder = true}}

	it := zip.iterator_create(&p.r)
	defer zip.iterator_destroy(&it)
	for fi in zip.iterate(&it) {
		if fi.type != .Regular && fi.type != .Directory do continue // links
		rest := fi.path
		if folder != "" {
			if !strings.has_prefix(rest, folder) || len(rest) <= len(folder) || rest[len(folder)] != '/' do continue
			rest = rest[len(folder) + 1:]
		}
		path := strings.concatenate({"/", strings.trim_right(rest, "/")}, context.temp_allocator)
		// Only names that a script can say, and the first of two that are the same
		if shown, ok := jail_clean("/", path); !ok || shown != path || path in p.items do continue
		if fi.type == .Directory {
			pack_folder(p, path)
			continue
		}
		up := path[:max(strings.last_index_byte(path, '/'), 1)]
		if !pack_folder(p, up) do continue // it is a file
		key := strings.clone(path)
		p.items[key] = {
			stat = {size = fi.size, modified = time.time_to_unix_nano(fi.modification_time)},
			handle = fi.handle,
		}
		append(&(&p.items[up]).names, key[strings.last_index_byte(key, '/') + 1:])
	}
	for _, &item in p.items do slice.sort(item.names[:])
}

// Adds a folder and those above it.
@(private="file")
pack_folder :: proc(p: ^Pack, path: string) -> bool {
	if item, there := p.items[path]; there do return item.stat.folder
	up := path[:max(strings.last_index_byte(path, '/'), 1)]
	pack_folder(p, up) or_return
	key := strings.clone(path)
	p.items[key] = {stat = {folder = true}}
	append(&(&p.items[up]).names, key[strings.last_index_byte(key, '/') + 1:])
	return true
}

// The first name in `shown` that is written differently in the pack, or "".
@(private)
pack_wrong_case :: proc(p: ^Pack, shown: string) -> string {
	if shown in p.items do return ""
	for i in 1 ..= len(shown) {
		if (i < len(shown) && shown[i] != '/') || shown[:i] in p.items do continue
		cut := strings.last_index_byte(shown[:i], '/')
		if up, there := p.items[shown[:max(cut, 1)]]; there {
			for name in up.names do if strings.equal_fold(name, shown[cut + 1:i]) do return name
		}
		return ""
	}
	return ""
}

// The file in the pack that a path from vm_path means. nil, true: it isn't there.
@(private="file")
packed :: proc(vm: ^VM, real: string) -> (item: ^Pack_Item, path: string, is: bool) {
	if vm.pack == nil do return
	m, rest := mount_of(real) or_return
	if m != .Assets do return
	is = true
	shown, ok := jail_clean("/", rest)
	if !ok do return
	return &vm.pack.items[shown], shown, true
}

@(private="file")
pack_read :: proc(p: ^Pack, item: ^Pack_Item, allocator := context.allocator) -> (data: []u8, err: os.Error) {
	if item.stat.size > i64(PACK_FILE_MAX) do return nil, .Out_Of_Memory
	out := make([dynamic]u8, 0, int(clamp(item.stat.size, 0, 1 << 20)), allocator) // the size is only what the zip says
	if e := zip.extract_to_dynamic(&p.r, item.handle, &out); e != nil {
		delete(out)
		if o, is := e.(os.Error); is do return nil, o
		return nil, .Invalid_File // damaged
	}
	return out[:], nil
}

// Reads a whole file. `real` is what vm_path gave, or an argument with vm_guard_path.
vm_file_read :: proc(vm: ^VM, real: string, allocator := context.allocator) -> (data: []u8, err: os.Error) {
	item, _, is := packed(vm, real)
	if !is do return os.read_entire_file(real, allocator)
	if item == nil do return nil, .Not_Exist
	if item.stat.folder do return nil, .Invalid_File
	return pack_read(vm.pack, item, allocator)
}

// Reads up to len(buf) bytes from `offset`. n is only less at the end.
vm_file_read_at :: proc(vm: ^VM, real: string, buf: []u8, offset: i64) -> (n: int, err: os.Error) {
	if item, path, is := packed(vm, real); is {
		if item == nil do return 0, .Not_Exist
		if item.stat.folder do return 0, .Invalid_File
		p := vm.pack
		sync.mutex_lock(&p.lock)
		defer sync.mutex_unlock(&p.lock)
		if p.last != path {
			data := pack_read(p, item, runtime.heap_allocator()) or_return
			delete(p.bytes, runtime.heap_allocator())
			p.bytes = data
			for key in p.items do if key == path do p.last = key
		}
		if offset >= 0 && offset < i64(len(p.bytes)) do n = copy(buf, p.bytes[offset:])
		if offset + i64(n) >= i64(len(p.bytes)) { // read to the end
			delete(p.bytes, runtime.heap_allocator())
			p.bytes, p.last = nil, ""
		}
		return n, nil
	}
	f := os.open(real) or_return
	defer os.close(f)
	for n < len(buf) {
		k, rerr := os.read_at(f, buf[n:], offset + i64(n))
		n += k
		if rerr == .EOF || (rerr == nil && k == 0) do break // it shrank meanwhile
		if rerr != nil do return n, rerr
	}
	return n, nil
}

// The whole of a packed file, which stays in memory until the pack is closed: for
// zip files in there, that are opened again for everything that is read from them.
vm_file_keep :: proc(vm: ^VM, real: string) -> (data: []u8, err: os.Error) {
	item, path, is := packed(vm, real)
	if !is || item == nil do return nil, .Not_Exist
	if item.stat.folder do return nil, .Invalid_File
	p := vm.pack
	sync.mutex_lock(&p.lock)
	defer sync.mutex_unlock(&p.lock)
	if known, there := p.kept[path]; there do return known, nil
	data = pack_read(p, item, runtime.heap_allocator()) or_return
	context.allocator = runtime.heap_allocator()
	for key in p.items do if key == path do p.kept[key] = data
	return
}

// What is at a path. Not ok: nothing, or it can't be read.
vm_file_stat :: proc(vm: ^VM, real: string) -> (stat: File_Stat, ok: bool) {
	if item, _, is := packed(vm, real); is do return item.stat if item != nil else {}, item != nil
	info, err := os.stat(real, context.temp_allocator)
	if err != nil do return {}, os.exists(real)
	return {folder = info.type == .Directory, size = info.size, modified = time.time_to_unix_nano(info.modification_time)}, true
}

// The names in a folder, sorted.
vm_file_list :: proc(vm: ^VM, real: string, allocator := context.temp_allocator) -> (names: []File_Name, err: os.Error) {
	if item, path, is := packed(vm, real); is {
		if item == nil do return nil, .Not_Exist
		if !item.stat.folder do return nil, .Invalid_Dir
		names = make([]File_Name, len(item.names), allocator)
		for name, i in item.names {
			sub := strings.concatenate({path if path != "/" else "", "/", name}, context.temp_allocator)
			names[i] = {name = name, folder = vm.pack.items[sub].stat.folder}
		}
		return
	}
	entries := os.read_all_directory_by_path(real, context.temp_allocator) or_return
	names = make([]File_Name, len(entries), allocator)
	for e, i in entries {
		names[i] = {strings.clone(e.name, allocator), e.type == .Directory, e.type != .Directory && e.type != .Regular}
	}
	slice.sort_by(names, proc(x, y: File_Name) -> bool { return x.name < y.name })
	return
}

// Is this path, from vm_path, in a pack? Then it is no path to the system.
vm_is_packed :: proc(vm: ^VM, real: string) -> bool {
	_, _, is := packed(vm, real)
	return is
}
