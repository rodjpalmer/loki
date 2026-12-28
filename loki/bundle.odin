// Self-contained executable bundle format ("LOKIBIN1" trailer appended to
// loki-cli or loki runtime executables by tools/loki-c).
package loki

import "core:c/libc"
import "core:encoding/endian"
import "core:hash"
import "core:mem"
import "core:os"
import "core:strings"

BUNDLE_MAGIC :: "LOKIBIN1"
BUNDLE_FOOTER_SIZE :: 24 // 8B magic + 8B offset + 4B size + 4B crc32
BUNDLE_VERSION :: u32(1)

Bundle :: struct {
	entry:       string,
	collections: map[string]string, // collection name -> virtual dir
	files:       map[string]string, // virtual path -> source text
}

bundle_destroy :: proc(b: ^Bundle, allocator := context.allocator) {
	delete(b.entry, allocator)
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

// Encodes a Bundle into a binary payload (without the 24-byte footer).
bundle_encode :: proc(b: ^Bundle, allocator := context.allocator) -> []u8 {
	out := make([dynamic]u8, 0, 1024, allocator)
	put_u32 := proc(buf: ^[dynamic]u8, v: u32) {
		tmp: [4]u8
		endian.put_u32(tmp[:], .Little, v)
		append(buf, ..tmp[:])
	}
	put_str := proc(buf: ^[dynamic]u8, s: string) {
		tmp: [4]u8
		endian.put_u32(tmp[:], .Little, u32(len(s)))
		append(buf, ..tmp[:])
		append(buf, ..transmute([]u8)s)
	}

	put_u32(&out, BUNDLE_VERSION)
	put_str(&out, b.entry)

	put_u32(&out, u32(len(b.collections)))
	for k, v in b.collections {
		put_str(&out, k)
		put_str(&out, v)
	}

	put_u32(&out, u32(len(b.files)))
	for k, v in b.files {
		put_str(&out, k)
		put_str(&out, v)
	}
	return out[:]
}

// Decodes a Bundle from a payload slice.
bundle_decode :: proc(data: []u8, allocator := context.allocator) -> (b: Bundle, ok: bool) {
	pos := 0
	read_u32 := proc(data: []u8, pos: ^int) -> (u32, bool) {
		if pos^ + 4 > len(data) do return 0, false
		v, _ := endian.get_u32(data[pos^ : pos^ + 4], .Little)
		pos^ += 4
		return v, true
	}
	read_str := proc(data: []u8, pos: ^int, alloc: mem.Allocator) -> (string, bool) {
		if pos^ + 4 > len(data) do return "", false
		n, _ := endian.get_u32(data[pos^ : pos^ + 4], .Little)
		pos^ += 4
		if pos^ + int(n) > len(data) do return "", false
		s := strings.clone(string(data[pos^ : pos^ + int(n)]), alloc)
		pos^ += int(n)
		return s, true
	}

	ver, vok := read_u32(data, &pos)
	if !vok || ver != BUNDLE_VERSION do return {}, false

	b.collections = make(map[string]string, 4, allocator)
	b.files = make(map[string]string, 8, allocator)

	entry, eok := read_str(data, &pos, allocator)
	if !eok { bundle_destroy(&b, allocator); return {}, false }
	b.entry = entry

	nc, ncok := read_u32(data, &pos)
	if !ncok { bundle_destroy(&b, allocator); return {}, false }
	for _ in 0 ..< nc {
		k, kok := read_str(data, &pos, allocator)
		v, vok2 := read_str(data, &pos, allocator)
		if !kok || !vok2 {
			delete(k, allocator); delete(v, allocator)
			bundle_destroy(&b, allocator)
			return {}, false
		}
		b.collections[k] = v
	}

	nf, nfok := read_u32(data, &pos)
	if !nfok { bundle_destroy(&b, allocator); return {}, false }
	for _ in 0 ..< nf {
		k, kok := read_str(data, &pos, allocator)
		v, vok2 := read_str(data, &pos, allocator)
		if !kok || !vok2 {
			delete(k, allocator); delete(v, allocator)
			bundle_destroy(&b, allocator)
			return {}, false
		}
		b.files[k] = v
	}

	if pos != len(data) {
		bundle_destroy(&b, allocator)
		return {}, false
	}
	return b, true
}

// Writes stub_bytes + encoded bundle payload + 24-byte LOKIBIN1 footer to out_path.
bundle_write_executable :: proc(stub_bytes: []u8, b: ^Bundle, out_path: string) -> bool {
	// If stub itself already has a bundle trailer, strip it first so re-bundling is clean.
	base := stub_bytes
	if len(base) >= BUNDLE_FOOTER_SIZE {
		tail := base[len(base) - BUNDLE_FOOTER_SIZE:]
		if string(tail[0:8]) == BUNDLE_MAGIC {
			off, _ := endian.get_u64(tail[8:16], .Little)
			if off < u64(len(base)) do base = base[:int(off)]
		}
	}

	payload := bundle_encode(b, context.temp_allocator)
	crc := hash.crc32(payload)

	footer: [BUNDLE_FOOTER_SIZE]u8
	copy(footer[0:8], transmute([]u8)string(BUNDLE_MAGIC))
	endian.put_u64(footer[8:16], .Little, u64(len(base)))
	endian.put_u32(footer[16:20], .Little, u32(len(payload)))
	endian.put_u32(footer[20:24], .Little, crc)

	cpath := strings.clone_to_cstring(out_path, context.temp_allocator)
	f := libc.fopen(cpath, "wb")
	if f == nil do return false
	defer libc.fclose(f)

	if len(base) > 0 && int(libc.fwrite(raw_data(base), 1, uint(len(base)), f)) != len(base) do return false
	if len(payload) > 0 && int(libc.fwrite(raw_data(payload), 1, uint(len(payload)), f)) != len(payload) do return false
	if int(libc.fwrite(&footer[0], 1, BUNDLE_FOOTER_SIZE, f)) != BUNDLE_FOOTER_SIZE do return false
	return true
}

// Inspects an executable file for an appended LOKIBIN1 bundle.
bundle_read_file :: proc(exe_path: string, allocator := context.allocator) -> (b: Bundle, found: bool) {
	cpath := strings.clone_to_cstring(exe_path, context.temp_allocator)
	f := libc.fopen(cpath, "rb")
	if f == nil do return {}, false
	defer libc.fclose(f)

	if libc.fseek(f, 0, .END) != 0 do return {}, false
	file_size := i64(libc.ftell(f))
	if file_size < BUNDLE_FOOTER_SIZE do return {}, false

	if libc.fseek(f, libc.long(file_size - BUNDLE_FOOTER_SIZE), .SET) != 0 do return {}, false
	footer: [BUNDLE_FOOTER_SIZE]u8
	if libc.fread(&footer[0], 1, BUNDLE_FOOTER_SIZE, f) != BUNDLE_FOOTER_SIZE do return {}, false

	if string(footer[0:8]) != BUNDLE_MAGIC do return {}, false
	off, _ := endian.get_u64(footer[8:16], .Little)
	sz, _  := endian.get_u32(footer[16:20], .Little)
	crc, _ := endian.get_u32(footer[20:24], .Little)

	if i64(off) < 0 || i64(off) + i64(sz) + BUNDLE_FOOTER_SIZE != file_size do return {}, false

	if libc.fseek(f, libc.long(off), .SET) != 0 do return {}, false
	payload := make([]u8, int(sz), context.temp_allocator)
	if int(libc.fread(raw_data(payload), 1, uint(sz), f)) != int(sz) do return {}, false
	if hash.crc32(payload) != crc do return {}, false

	return bundle_decode(payload, allocator)
}

// Checks the currently running executable for an embedded LOKIBIN1 bundle.
bundle_read_self :: proc(allocator := context.allocator) -> (b: Bundle, found: bool) {
	path := self_executable_path(context.temp_allocator)
	if path == "" do return {}, false
	return bundle_read_file(path, allocator)
}

// Installs a Bundle into `vm` (registers its collections and in-memory read_file)
// and loads its entry script.
@(private)
active_bundle: ^Bundle

vm_load_bundle :: proc(vm: ^VM, b: ^Bundle) -> bool {
	for k, v in b.collections {
		vm_add_collection(vm, k, v)
	}
	active_bundle = b
	prev_reader := vm.read_file
	vm.read_file = proc(path: string, allocator: mem.Allocator) -> (string, bool) {
		if active_bundle == nil do return "", false
		norm := path_norm(path)
		defer delete(norm)
		if src, ok := active_bundle.files[norm]; ok {
			return strings.clone(src, allocator), true
		}
		if src, ok := active_bundle.files[path]; ok {
			return strings.clone(src, allocator), true
		}
		return "", false
	}
	defer {
		vm.read_file = prev_reader
		active_bundle = nil
	}
	entry_src, ok := b.files[b.entry]
	if !ok {
		vm.err = "bundle: missing entry script"
		return false
	}
	return vm_load(vm, entry_src, b.entry)
}

// Cross-platform lookup of the current executable's path on disk.
self_executable_path :: proc(allocator := context.allocator) -> string {
	when ODIN_OS == .Windows {
		return self_exe_windows(allocator)
	} else {
		if len(os.args) > 0 {
			// On Linux, /proc/self/exe works even if invoked via PATH.
			when ODIN_OS == .Linux {
				if p, err := os.read_link("/proc/self/exe", allocator); err == nil && len(p) > 0 {
					return p
				}
			}
			return strings.clone(os.args[0], allocator)
		}
		return ""
	}
}
