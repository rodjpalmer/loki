// The two folders of a program itself: assets, which it only reads, and state,
// where it keeps what it saves. loki:app (fs/app.odin) hands them to scripts.
//
// A path in one of them starts with "assets:/" or "state:/" instead of a real
// folder. vm_path knows both, so every native that opens files does. Such a path
// can't leave its folder, by ".." or by a link, and what may be done with it
// doesn't depend on the root or the bastion of the VM: a VM only has these
// folders if its host gives them with vm_set_app.
package loki

import "core:fmt"
import "core:os"
import "core:strings"
import "core:sync"

Mount :: enum u8 { Assets, State }

@(rodata)
MOUNT_START := [Mount]string{.Assets = "assets:/", .State = "state:/"}

// Where assets and state of the program are. "": there are none. Neither has to exist.
vm_set_app :: proc(vm: ^VM, assets, state: string) {
	pack_close(vm.pack)
	vm.pack = nil
	for dir, m in ([Mount]string{.Assets = assets, .State = state}) {
		delete(vm.mounts[m], vm.allocator)
		vm.mounts[m] = ""
		if dir == "" do continue
		abs, err := os.get_absolute_path(dir, context.temp_allocator)
		if err == nil do vm.mounts[m] = strings.clone(strings.trim_right(slashed(abs), "/"), vm.allocator)
	}
}

// The usual places: next to the script, or to the executable.
vm_set_app_dir :: proc(vm: ^VM, dir: string) {
	d := dir if dir != "" else "."
	vm_set_app(vm, strings.concatenate({d, "/assets"}, context.temp_allocator), strings.concatenate({d, "/state"}, context.temp_allocator))
}

@(private)
mounts_clone :: proc(vm: ^VM) -> (out: [Mount]string) {
	for dir, m in vm.mounts do out[m] = strings.clone(dir)
	return
}

@(private)
mounts_free :: proc(mounts: [Mount]string) {
	for dir in mounts do delete(dir)
}

// Is it a path in assets or state? `rest` is what comes after the start.
mount_of :: proc(path: string) -> (m: Mount, rest: string, ok: bool) {
	for start, x in MOUNT_START {
		if strings.has_prefix(path, start) do return x, path[len(start):], true
	}
	return
}

@(private)
mount_real :: proc(vm: ^VM, m: Mount, rest: string, allocator := context.temp_allocator) -> (real: string, ok: bool) {
	if m == .Assets && vm.pack != nil {
		shown := jail_clean("/", rest) or_return
		if pack_wrong_case(vm.pack, shown) != "" do return "", false
		return strings.concatenate({"assets:", shown}, allocator), true
	}
	dir := vm.mounts[m]
	if dir == "" do return "", false
	if info, err := os.lstat(dir, context.temp_allocator); err == nil && info.type == .Symlink do return "", false
	real = root_path(dir, "/", rest, allocator) or_return
	// Where the files are packed, and on other systems, Hero.PNG isn't hero.png
	if m == .Assets && wrong_case(dir, root_shown(dir, real)) != "" do return "", false
	return real, true
}

@(private)
mount_path :: proc(vm: ^VM, m: Mount, rest: string, op: Access, allocator := context.temp_allocator) -> (real: string, ok: bool) {
	#partial switch op {
	case .Fs_Stat, .Fs_Open:
	case .Fs_Mutate: if m == .Assets do return "", false
	case: return "", false
	}
	real = mount_real(vm, m, rest, allocator) or_return
	if m == .State do state_make(vm, op == .Fs_Mutate)
	return real, true
}

// vm_shown_path for something found by way of `like`, a path of the script: in
// assets and state it goes on like that one.
vm_shown_like :: proc(vm: ^VM, real, like: string, allocator := context.temp_allocator) -> string {
	m, _, is := mount_of(like)
	if !is do return vm_shown_path(vm, real, allocator)
	if vm_is_packed(vm, real) do return strings.clone(real, allocator)
	shown := root_shown(vm.mounts[m], real)
	if shown == "" do return ""
	return strings.concatenate({MOUNT_START[m], shown[1:]}, allocator)
}

// Why vm_path said no.
@(private)
path_refusal :: proc(vm: ^VM, path: string) -> (kind: Error_Kind, text: string) {
	m, rest, is := mount_of(path)
	if !is do return .Denied, fmt.tprintf("%s: this script may not use it", path)
	if m == .Assets && vm.pack != nil {
		shown, ok := jail_clean("/", rest)
		if !ok do return .Denied, fmt.tprintf("%s: this isn't a name inside that folder, or it is a link", path)
		if name := pack_wrong_case(vm.pack, shown); name != "" do return .NotFound, fmt.tprintf("%s: the name is '%s', and capitals count", path, name)
		return .Denied, fmt.tprintf("%s: assets can only be read", path)
	}
	dir := vm.mounts[m]
	if dir == "" do return .NotFound, fmt.tprintf("%s: this script has no folder for that", path)
	if real, ok := root_path(dir, "/", rest); ok {
		if m == .Assets {
			if name := wrong_case(dir, root_shown(dir, real)); name != "" do return .NotFound, fmt.tprintf("%s: the name is '%s', and capitals count", path, name)
			return .Denied, fmt.tprintf("%s: assets can only be read", path)
		}
	}
	return .Denied, fmt.tprintf("%s: this isn't a name inside that folder, or it is a link", path)
}

// The first name in `shown` that is written differently on the disk, or "". Only
// Windows opens a file by such a name.
@(private)
wrong_case :: proc(dir, shown: string) -> string {
	when ODIN_OS == .Windows {
		for i in 1 ..= len(shown) {
			if i < len(shown) && shown[i] != '/' do continue
			if i == 1 do continue
			from := strings.last_index_byte(shown[:i], '/') + 1
			name := name_on_disk(strings.concatenate({dir, shown[:i]}, context.temp_allocator))
			if name == "" do return "" // doesn't exist
			if name != shown[from:i] do return name
		}
	}
	return ""
}

@(private="file")
state_lock: sync.Mutex

// The state folder comes into being when it is first written to, or first used
// if assets/skeleton has something to begin with. All of that is there, or
// nothing: it is copied under another name. If it can't be made, what follows
// fails with the reason.
@(private="file")
state_make :: proc(vm: ^VM, write: bool) {
	dir := vm.mounts[.State]
	if os.is_directory(dir) do return
	skeleton := ""
	if vm.pack != nil do skeleton = "assets:/skeleton"
	else if vm.mounts[.Assets] != "" do skeleton = strings.concatenate({vm.mounts[.Assets], "/skeleton"}, context.temp_allocator)
	has := false
	if skeleton != "" do has = (vm_file_stat(vm, skeleton) or_else {}).folder
	if !write && !has do return
	sync.mutex_lock(&state_lock)
	defer sync.mutex_unlock(&state_lock)
	if os.exists(dir) do return
	if !has {
		_ = os.make_directory_all(dir)
		return
	}
	next := fmt.tprintf("%s.new-%d", dir, os.get_pid())
	_ = os.remove_all(next)
	if !copy_tree(vm, skeleton, next) || os.rename(next, dir) != nil do _ = os.remove_all(next) // or another process was first
}

// Files and folders; links stay behind.
@(private="file")
copy_tree :: proc(vm: ^VM, from, to: string) -> bool {
	if os.make_directory_all(to) != nil do return false
	entries, err := vm_file_list(vm, from)
	if err != nil do return false
	for e in entries {
		a := strings.concatenate({from, "/", e.name}, context.temp_allocator)
		b := strings.concatenate({to, "/", e.name}, context.temp_allocator)
		switch {
		case e.folder: copy_tree(vm, a, b) or_return
		case !e.link:
			// not copy_file: assets may be read-only files, state isn't
			data, rerr := vm_file_read(vm, a)
			if rerr != nil do return false
			defer delete(data)
			if os.write_entire_file(b, data) != nil do return false
		}
	}
	return true
}
