// What goes with a program besides its code: its assets, which end up inside it, its name
// and icon for Windows, and the DLLs of SDL3, which are put next to it.
package main

import "core:fmt"
import "core:image"
import "core:image/png"
import "core:os"
import "core:slice"
import "core:strconv"
import "core:strings"
import "core:unicode/utf16"
import loki "../../loki"

_ :: png // so that image.load_from_bytes knows it

// The folder of a script, and its meta.toml: "" if it has none, or if that is about another script.
program_meta :: proc(script: string, folder: bool) -> (dir, text: string) {
	dir = "."
	if cut := strings.last_index_any(script, "/\\"); cut >= 0 do dir = strings.clone(script[:max(cut, 1)])
	data, err := os.read_entire_file(fmt.tprintf("%s/%s", dir, loki.META_FILE), context.allocator)
	if err != nil do return dir, ""
	if entry, _, _ := loki.folder_script(dir); !folder && !same_file(entry, script) do return dir, ""
	return dir, string(data)
}

// Is there anything to pack?
has_files :: proc(dir: string) -> bool {
	entries, err := os.read_all_directory_by_path(dir, context.temp_allocator)
	if err != nil do return false
	for e in entries do if e.type != .Directory || has_files(fmt.tprintf("%s/%s", dir, e.name)) do return true
	return false
}

// The kinds of files in there: ".png", lower case
file_kinds :: proc(dir: string, kinds: ^[dynamic]string) {
	entries, err := os.read_all_directory_by_path(dir, context.temp_allocator)
	if err != nil do return
	for e in entries {
		if e.type == .Directory do file_kinds(fmt.tprintf("%s/%s", dir, e.name), kinds)
		dot := strings.last_index_byte(e.name, '.')
		if e.type == .Directory || dot < 0 do continue
		kind := strings.to_lower(e.name[dot:], context.temp_allocator)
		if !slice.contains(kinds[:], kind) do append(kinds, kind)
	}
}

// --- DLLs -----------------------------------------------------------------------------------

// SDL3_image needs a library of its own for some pictures: only for those that the assets have.
@(private="file")
DLLS := [?][2]string{
	{"SDL3.dll", ""}, {"SDL3_image.dll", ""}, {"SDL3_ttf.dll", ""},
	{"libtiff-6.dll", ".tif .tiff"}, {"libavif-16.dll", ".avif"},
	{"libwebp-7.dll", ".webp"}, {"libwebpdemux-2.dll", ".webp"}, {"libwebpmux-3.dll", ".webp"},
}

// Puts the DLLs of a program next to it, but keeps those that are there. `missing`: those it can't find.
copy_dlls :: proc(exe_path, assets: string) -> (needed, missing: []string) {
	to := "."
	if cut := strings.last_index_any(exe_path, "/\\"); cut >= 0 do to = exe_path[:max(cut, 1)]
	kinds := make([dynamic]string, context.temp_allocator)
	file_kinds(assets, &kinds)
	from := make([dynamic]string, context.temp_allocator)
	if dir, err := os.get_executable_directory(context.temp_allocator); err == nil do append(&from, dir)
	if _, out, _, err := os.process_exec({command = {"odin", "root"}}, context.temp_allocator); err == nil {
		root := strings.trim_right(strings.trim_space(string(out)), "/\\")
		for sub in ([]string{"", "/image", "/ttf"}) do append(&from, fmt.tprintf("%s/vendor/sdl3%s", root, sub))
	}
	did, not := make([dynamic]string, context.temp_allocator), make([dynamic]string, context.temp_allocator)
	next: for dll in DLLS {
		wanted := dll[1] == ""
		for kind in kinds do wanted ||= slice.contains(strings.fields(dll[1], context.temp_allocator), kind)
		if !wanted do continue
		target := fmt.tprintf("%s/%s", to, dll[0])
		if os.exists(target) {
			append(&did, dll[0])
			continue
		}
		for dir in from {
			data, err := os.read_entire_file(fmt.tprintf("%s/%s", dir, dll[0]), context.allocator)
			if err != nil do continue
			defer delete(data)
			// Under another name first: a second loki-tp may be doing the same
			part := fmt.tprintf("%s.%d", target, os.get_pid())
			if os.write_entire_file(part, data) == nil && (os.rename(part, target) == nil || os.exists(target)) do append(&did, dll[0])
			else do append(&not, dll[0])
			_ = os.remove(part)
			continue next
		}
		append(&not, dll[0])
	}
	return did[:], not[:]
}

// --- Name, version and icon, as a .res file for the linker ------------------------------------

@(private="file") RT_ICON    :: 3
@(private="file") RT_GROUP   :: 14
@(private="file") RT_VERSION :: 16

make_resources :: proc(about: loki.Meta_About, dir: string) -> (res: []u8, err: string) {
	b := make([dynamic]u8)
	resource(&b, 0, 0, nil) // every .res begins with an empty one
	if about.icon != "" {
		file := fmt.tprintf("%s/%s", dir, about.icon)
		data, rerr := os.read_entire_file(file, context.allocator)
		if rerr != nil do return nil, fmt.tprintf("can't read the icon %s", file)
		defer delete(data)
		if err = icons(&b, data, file); err != "" do return
	}
	resource(&b, RT_VERSION, 1, version_info(about))
	return b[:], ""
}

@(private="file")
put :: proc(b: ^[dynamic]u8, vals: ..int) { // 16 bits each
	for v in vals do append(b, u8(v), u8(v >> 8))
}
@(private="file")
put32 :: proc(b: ^[dynamic]u8, vals: ..int) {
	for v in vals do put(b, v & 0xFFFF, v >> 16 & 0xFFFF)
}
@(private="file")
align4 :: proc(b: ^[dynamic]u8) { for len(b) % 4 != 0 do append(b, 0) }

@(private="file")
resource :: proc(b: ^[dynamic]u8, type, id: int, data: []u8) {
	align4(b)
	put32(b, len(data), 32)
	put(b, 0xFFFF, type, 0xFFFF, id)
	put32(b, 0)
	put(b, 0x1030 if type != 0 else 0, 0x0409 if type != 0 else 0)
	put32(b, 0, 0)
	append(b, ..data)
	align4(b)
}

// One node of a version resource. Its length goes in when the ones inside are done: node_end.
@(private="file")
node :: proc(b: ^[dynamic]u8, key: string, value_len: int, text: bool) -> (start: int) {
	align4(b)
	start = len(b)
	put(b, 0, value_len, 1 if text else 0)
	wide(b, key)
	align4(b)
	return
}
@(private="file")
node_end :: proc(b: ^[dynamic]u8, start: int) {
	n := len(b) - start
	b[start], b[start + 1] = u8(n), u8(n >> 8)
}
@(private="file")
wide :: proc(b: ^[dynamic]u8, s: string) -> (n: int) { // units, with the zero
	units := make([]u16, len(s) + 1, context.temp_allocator)
	n = utf16.encode_string(units, s) + 1
	for u in units[:n - 1] do put(b, int(u))
	put(b, 0)
	return
}

@(private="file")
version_info :: proc(about: loki.Meta_About) -> []u8 {
	b := make([dynamic]u8, context.temp_allocator)
	parts: [4]int // of 1.2.3
	i := 0
	for part in strings.split(about.version, ".", context.temp_allocator) {
		if i == 4 do break
		n, _ := strconv.parse_int(part[:digits(part)], 10)
		parts[i] = min(n, 65535)
		i += 1
	}
	digits :: proc(s: string) -> int {
		for c, at in s do if c < '0' || c > '9' do return at
		return len(s)
	}
	root := node(&b, "VS_VERSION_INFO", 52, false)
	high, low := parts[0] << 16 | parts[1], parts[2] << 16 | parts[3]
	put32(&b, 0xFEEF04BD, 0x10000, high, low, high, low, 0x3F, 0, 0x40004, 1, 0, 0, 0)
	info := node(&b, "StringFileInfo", 0, true)
	table := node(&b, "040904B0", 0, true)
	for pair in ([][2]string{
		{"CompanyName", about.author}, {"FileDescription", about.name}, {"FileVersion", about.version},
		{"ProductName", about.name}, {"ProductVersion", about.version},
	}) {
		if pair[1] == "" do continue
		at := node(&b, pair[0], 0, true)
		n := wide(&b, pair[1])
		b[at + 2], b[at + 3] = u8(n), u8(n >> 8)
		node_end(&b, at)
	}
	node_end(&b, table)
	node_end(&b, info)
	vars := node(&b, "VarFileInfo", 0, true)
	lang := node(&b, "Translation", 4, false)
	put(&b, 0x0409, 0x04B0)
	node_end(&b, lang)
	node_end(&b, vars)
	node_end(&b, root)
	return b[:]
}

@(private="file") ICON_SIZES := [?]int{256, 128, 64, 48, 32, 24, 16}

// The picture in every size that Windows shows, up to its own
@(private="file")
icons :: proc(b: ^[dynamic]u8, data: []u8, file: string) -> (err: string) {
	img, ierr := image.load_from_bytes(data, {.alpha_add_if_missing})
	if ierr != nil do return fmt.tprintf("the icon %s isn't a PNG", file)
	defer image.destroy(img)
	if img.width != img.height || img.width < 16 do return fmt.tprintf("the icon %s is %d x %d: it should be square, best 256 x 256", file, img.width, img.height)
	pixels := img.pixels[:]
	if img.channels != 4 || img.depth != 8 || len(pixels) < img.width * img.width * 4 {
		return fmt.tprintf("the icon %s should have 8 bits for each of red, green, blue and alpha", file)
	}
	group := make([dynamic]u8, context.temp_allocator)
	count := 0
	for size in ICON_SIZES do if size <= img.width do count += 1
	put(&group, 0, 1, count)
	id := 0
	for size in ICON_SIZES {
		if size > img.width do continue
		id += 1
		dib := icon_image(pixels, img.width, size)
		resource(b, RT_ICON, id, dib)
		append(&group, u8(size), u8(size), 0, 0) // 256 is 0
		put(&group, 1, 32)
		put32(&group, len(dib))
		put(&group, id)
	}
	resource(b, RT_GROUP, 1, group[:])
	return ""
}

// `size` pixels wide, from one that is `from` wide: each is the mean of those it covers
@(private="file")
icon_image :: proc(pixels: []u8, from, size: int) -> []u8 {
	b := make([dynamic]u8, context.temp_allocator)
	put32(&b, 40, size, size * 2)
	put(&b, 1, 32)
	put32(&b, 0, 0, 0, 0, 0, 0)
	for row := size - 1; row >= 0; row -= 1 { // the lowest first
		for col in 0 ..< size {
			sum: [4]int
			n := 0
			for y in row * from / size ..< max((row + 1) * from / size, row * from / size + 1) {
				for x in col * from / size ..< max((col + 1) * from / size, col * from / size + 1) {
					p := pixels[(y * from + x) * 4:]
					a := int(p[3])
					for c in 0 ..< 3 do sum[c] += int(p[c]) * a
					sum[3] += a
					n += 1
				}
			}
			a := max(sum[3], 1)
			append(&b, u8(sum[2] / a), u8(sum[1] / a), u8(sum[0] / a), u8(sum[3] / n))
		}
	}
	for _ in 0 ..< (size + 31) / 32 * 4 * size do append(&b, 0) // the mask: alpha decides
	return b[:]
}
