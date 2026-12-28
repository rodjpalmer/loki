// Self-contained executable bundle format ("LOKIBIN1" trailer appended to
// the runner by tools/loki-c).
package loki

import "core:encoding/endian"
import "core:hash"
import "core:mem"
import "core:os"
import "core:strings"

BUNDLE_MAGIC :: "LOKIBIN1"
NATIVE_MAGIC :: "LOKINAT1" // a program from loki-c -native (native_image.odin)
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
	return payload_write_executable(stub_bytes, bundle_encode(b, context.temp_allocator), BUNDLE_MAGIC, out_path)
}

// The runner followed by a payload and its footer. `magic` (8 bytes) says what it is.
payload_write_executable :: proc(stub_bytes, payload: []u8, magic: string, out_path: string) -> bool {
	// If stub itself already has a trailer, strip it first so re-bundling is clean.
	base := stub_bytes
	if len(base) >= BUNDLE_FOOTER_SIZE {
		tail := base[len(base) - BUNDLE_FOOTER_SIZE:]
		if m := string(tail[0:8]); m == BUNDLE_MAGIC || m == NATIVE_MAGIC {
			off, _ := endian.get_u64(tail[8:16], .Little)
			if off < u64(len(base)) do base = base[:int(off)]
		}
	}

	footer: [BUNDLE_FOOTER_SIZE]u8
	copy(footer[0:8], magic)
	endian.put_u64(footer[8:16], .Little, u64(len(base)))
	endian.put_u32(footer[16:20], .Little, u32(len(payload)))
	endian.put_u32(footer[20:24], .Little, hash.crc32(payload))

	// core:os and not libc.fopen: that doesn't take UTF-8 paths on Windows.
	f, err := os.open(out_path, {.Write, .Create, .Trunc})
	if err != nil do return false
	ok := true
	for part in ([][]u8{base, payload, footer[:]}) {
		n, werr := os.write(f, part)
		if werr != nil || n != len(part) {
			ok = false
			break
		}
	}
	return os.close(f) == nil && ok
}

// Inspects an executable file for an appended LOKIBIN1 bundle.
bundle_read_file :: proc(exe_path: string, allocator := context.allocator) -> (b: Bundle, found: bool) {
	payload := payload_read_file(exe_path, BUNDLE_MAGIC, context.temp_allocator) or_return
	return bundle_decode(payload, allocator)
}

// The payload at the end of an executable file, if it has one of that kind.
payload_read_file :: proc(exe_path, magic: string, allocator := context.allocator) -> (payload: []u8, found: bool) {
	f, err := os.open(exe_path)
	if err != nil do return nil, false
	defer os.close(f)

	file_size, serr := os.file_size(f)
	if serr != nil || file_size < BUNDLE_FOOTER_SIZE do return nil, false

	read_all_at :: proc(f: ^os.File, buf: []u8, offset: i64) -> bool {
		done := 0
		for done < len(buf) {
			n, err := os.read_at(f, buf[done:], offset + i64(done))
			if n <= 0 do return false
			done += n
			if err != nil && done < len(buf) do return false
		}
		return true
	}
	footer: [BUNDLE_FOOTER_SIZE]u8
	if !read_all_at(f, footer[:], file_size - BUNDLE_FOOTER_SIZE) do return nil, false

	if string(footer[0:8]) != magic do return nil, false
	off, _ := endian.get_u64(footer[8:16], .Little)
	sz, _  := endian.get_u32(footer[16:20], .Little)
	crc, _ := endian.get_u32(footer[20:24], .Little)

	if i64(off) < 0 || i64(off) + i64(sz) + BUNDLE_FOOTER_SIZE != file_size do return nil, false

	payload = make([]u8, int(sz), allocator)
	if !read_all_at(f, payload, i64(off)) || hash.crc32(payload) != crc {
		delete(payload, allocator)
		return nil, false
	}
	return payload, true
}

// The image of the running program, if loki-c -native made it.
native_read_self :: proc(allocator := context.allocator) -> (image: []u8, found: bool) {
	path := self_executable_path(context.temp_allocator)
	if path == "" do return nil, false
	return payload_read_file(path, NATIVE_MAGIC, allocator)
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

vm_load_bundle :: proc(vm: ^VM, b: ^Bundle, run_init := true) -> bool {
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
		set_error(vm, "bundle: missing entry script")
		return false
	}
	return vm_load(vm, entry_src, b.entry, run_init = run_init)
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
