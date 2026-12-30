// The root: a VM whose scripts see one folder as the whole disk.
//
// With vm_set_root, "/" is that folder for every script of the VM and of the
// functions it spawns. Scripts and messages only ever have paths inside it, and
// native procedures only real ones. The bastion (bastion.odin) can then say more
// about the files in there.
package loki

import "core:fmt"
import "core:os"
import "core:strings"

// Locks the VM into a folder, for good. False if it isn't one. Add collections
// first: their folders may be outside, and scripts can still import from them.
vm_set_root :: proc(vm: ^VM, dir: string) -> bool {
	context.allocator = vm.allocator
	abs, err := os.get_absolute_path(dir, context.temp_allocator)
	if err != nil || !os.is_directory(abs) do return false
	for name, d in vm.collections {
		if a, aerr := os.get_absolute_path(d, vm.allocator); aerr == nil {
			vm.collections[name] = a
			delete(d)
		}
	}
	delete(vm.root)
	delete(vm.cwd)
	vm.root = strings.clone(strings.trim_right(slashed(abs), "/"))
	if vm.root == "" { // the real root of a POSIX system
		delete(vm.root)
		vm.root = strings.clone("/.")
	}
	vm.cwd = strings.clone("/")
	no_libraries_from_cwd()
	return true
}

// The real path for one that a script gave, if it may do this with it. Allocated
// with `allocator` if there is a root.
vm_path :: proc(vm: ^VM, path: string, op: Access, allocator := context.temp_allocator) -> (real: string, ok: bool) {
	if m, rest, is := mount_of(path); is do return mount_path(vm, m, rest, op, allocator)
	real = vm_real_path(vm, path, allocator) or_return
	if vm.bastion == nil do return real, true
	abs := real
	if vm.root == "" {
		abs = absolute_path(real) or_return
	}
	if !vm_allows(vm, {op = op, what = abs}) do return "", false
	return real, true
}

// In the temp allocator. The file itself doesn't have to exist, only its folder.
@(private)
absolute_path :: proc(path: string) -> (abs: string, ok: bool) {
	err: os.Error
	if abs, err = os.get_absolute_path(path if path != "" else ".", context.temp_allocator); err == nil do return abs, true
	// Only other systems than Windows come here: they follow the links, so it has to be there
	if _, lerr := os.lstat(path, context.temp_allocator); lerr == nil do return "", false // a link to nothing
	cut := strings.last_index_byte(path, '/')
	name := path[cut + 1:]
	if name == "" || name == "." || name == ".." do return "", false
	dir := "." if cut < 0 else path[:max(cut, 1)]
	if abs, err = os.get_absolute_path(dir, context.temp_allocator); err != nil do return "", false
	return strings.concatenate({strings.trim_right(abs, "/"), "/", name}, context.temp_allocator), true
}

// Only the path, for the host. Not ok: it can't be inside the root. Without a
// root every path is what it is.
vm_real_path :: proc(vm: ^VM, path: string, allocator := context.temp_allocator) -> (real: string, ok: bool) {
	if m, rest, is := mount_of(path); is do return mount_real(vm, m, rest, allocator)
	if vm.root == "" do return path, true
	return root_path(vm.root, vm.cwd, path, allocator)
}

// The path a script may see for a real one: "" if it is outside the root.
vm_shown_path :: proc(vm: ^VM, real: string, allocator := context.temp_allocator) -> string {
	return real if vm.root == "" else root_shown(vm.root, real, allocator)
}

// vm_real_path for a root and a current folder (inside it) without their VM.
root_path :: proc(root, cwd, path: string, allocator := context.temp_allocator) -> (real: string, ok: bool) {
	shown := jail_clean(cwd, path) or_return
	real = strings.concatenate({root, shown}, allocator)
	if len(shown) == 1 do real = real[:len(root)]
	return real, no_links(root, shown)
}

root_shown :: proc(root, real: string, allocator := context.temp_allocator) -> string {
	s := slashed(real, allocator)
	if s == root do return "/"
	if strings.has_prefix(s, root) && s[len(root)] == '/' do return s[len(root):]
	return ""
}

// May the script read a file that another one names, relative to its folder? `why` says
// why not. A file in assets can only name others in there, by their exact names.
vm_path_from :: proc(vm: ^VM, real_dir, relative: string) -> (why: string, kind: Error_Kind, ok: bool) {
	rel := slashed(relative)
	outside := fmt.tprintf("it refers to \"%s\", which this script may not use", relative)
	pack := vm_is_packed(vm, real_dir)
	root, at := vm.root, ""
	assets, mounted := pack, pack
	if pack {
		_, at, _ = mount_of(real_dir)
	} else do for dir, m in vm.mounts {
		if dir == "" do continue
		if shown := root_shown(dir, real_dir); shown != "" do root, at, assets, mounted = dir, shown, m == .Assets, true
	}
	if !mounted {
		if vm.root == "" {
			if vm.bastion == nil do return "", {}, true
			_, allowed := vm_path(vm, strings.concatenate({real_dir, relative}, context.temp_allocator), .Fs_Open)
			return outside, .Denied, allowed
		}
		at = vm_shown_path(vm, real_dir)
		if at == "" do return outside, .Denied, false
	}
	if strings.has_prefix(rel, "/") do return outside, .Denied, false
	at = strings.trim(at, "/")
	depth := strings.count(at, "/") + 1 if at != "" else 0
	at = strings.concatenate({"/", at}, context.temp_allocator)
	down := false
	rest := rel
	for name in strings.split_iterator(&rest, "/") {
		switch name {
		case "", ".":
		case "..":
			depth -= 1
			if down || depth < 0 do return outside, .Denied, false // a/link/.. isn't a
		case:
			down = true
		}
	}
	shown, clean := jail_clean(at, rel)
	if !clean do return outside, .Denied, false
	if !pack {
		real, inside := root_path(root, at, rel)
		if !inside || (!mounted && !vm_allows(vm, {op = .Fs_Open, what = real})) do return outside, .Denied, false
	}
	if assets {
		if name := pack_wrong_case(vm.pack, shown) if pack else wrong_case(root, shown); name != "" {
			return fmt.tprintf("it refers to \"%s\", but the name is '%s', and capitals count", relative, name), .NotFound, false
		}
	}
	return "", {}, true
}

@(private)
slashed :: proc(path: string, allocator := context.temp_allocator) -> string {
	when ODIN_OS == .Windows {
		s, _ := strings.replace_all(path, "\\", "/", allocator)
		return s
	} else {
		return path
	}
}

// Changes the folder that relative paths start from, in a VM with a root.
vm_set_cwd :: proc(vm: ^VM, dir: string) -> bool {
	real, ok := vm_real_path(vm, dir)
	if !ok || !os.is_directory(real) do return false
	next := strings.clone(vm_shown_path(vm, real), vm.allocator)
	delete(vm.cwd, vm.allocator)
	vm.cwd = next
	return true
}

// A path of a script without . and .., starting with "/". ".." at the top stays
// there. Not ok: a name that means something else to the system.
@(private)
jail_clean :: proc(cwd, path: string) -> (shown: string, ok: bool) {
	p, _ := strings.replace_all(path, "\\", "/", context.temp_allocator)
	parts := make([dynamic]string, context.temp_allocator)
	add :: proc(parts: ^[dynamic]string, p: string) -> bool {
		rest := p
		for name in strings.split_iterator(&rest, "/") {
			switch name {
			case "", ".":
			case "..": if len(parts) > 0 do pop(parts)
			case:
				if !jail_name(name) do return false
				append(parts, name)
			}
		}
		return true
	}
	if !strings.has_prefix(p, "/") do add(&parts, cwd) or_return
	add(&parts, p) or_return
	return strings.concatenate({"/", strings.join(parts[:], "/", context.temp_allocator)}, context.temp_allocator), true
}

// Windows takes "C:x" for another drive and "a:b" for a hidden stream of a,
// drops dots and spaces at the end (so ".. " would be ".."), and has devices in
// every folder. Refused everywhere, so a script works the same on all systems.
@(private = "file")
jail_name :: proc(name: string) -> bool {
	for c in transmute([]u8)name do if c < 32 || c == ':' do return false
	last := name[len(name) - 1]
	if last == '.' || last == ' ' do return false
	stem := name
	if dot := strings.index_byte(name, '.'); dot >= 0 do stem = name[:dot]
	stem = strings.to_upper(strings.trim_right(stem, " "), context.temp_allocator)
	switch stem {
	case "CON", "PRN", "AUX", "NUL", "CONIN$", "CONOUT$": return false
	}
	if strings.has_prefix(stem, "COM") || strings.has_prefix(stem, "LPT") {
		switch stem[3:] {
		case "0", "1", "2", "3", "4", "5", "6", "7", "8", "9", "¹", "²", "³": return false
		}
	}
	return true
}

// Links and junctions inside the root could lead out of it, so none are
// followed. Scripts have no way to make one.
@(private)
no_links :: proc(root, shown: string) -> bool {
	for i in 1 ..= len(shown) {
		if i < len(shown) && shown[i] != '/' do continue
		part := strings.concatenate({root, shown[:i]}, context.temp_allocator)
		info, err := os.lstat(part, context.temp_allocator)
		if err != nil do return err == .Not_Exist // then nothing below it exists either
		if info.type == .Symlink do return false
	}
	return true
}

// The real path of a file in vm_source_files, for the host.
vm_source_path :: proc(vm: ^VM, path: string) -> (string, bool) {
	if in_collection(vm, path) do return path, true
	return vm_real_path(vm, path)
}

// The real path of a file to import. Collections are the host's, also when
// their folders are outside the root.
@(private)
import_path :: proc(vm: ^VM, path: string) -> (string, bool) {
	if (vm.root == "" && vm.bastion == nil) || in_collection(vm, path) do return path, true
	return vm_path(vm, path, .Import)
}

@(private = "file")
in_collection :: proc(vm: ^VM, path: string) -> bool {
	p := path_norm(path)
	defer delete(p)
	for _, dir in vm.collections {
		d := path_norm(dir)
		defer delete(d)
		if strings.has_prefix(p, d) && len(p) > len(d) && p[len(d)] == '/' do return true
	}
	return false
}
