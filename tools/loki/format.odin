// loki -format: lays out scripts in the one standard way. How: loki/format.odin
package main

import "core:fmt"
import "core:io"
import "core:os"
import "core:slice"
import "core:strings"
import loki "../../loki"

// Files as they are named, and every .loki file in the folders. Returns 1 if one couldn't be
// done, and with `check`, which changes nothing, also if one isn't laid out this way yet.
format_files :: proc(paths: []string, check: bool) -> int {
	if len(paths) == 1 && paths[0] == "-" {
		src, rerr := os.read_entire_file(os.stdin, context.allocator)
		defer delete(src)
		if rerr != nil {
			fmt.eprintln("loki: can't read the input:", os.error_string(rerr))
			return 1
		}
		out, err := loki.format_source(string(src))
		defer delete(out)
		defer delete(err)
		if err != "" {
			fmt.eprintln("loki: input:", err)
			return 1
		}
		if check do return 0 if out == string(src) else 1
		io.write_string(os.to_stream(os.stdout), out)
		return 0
	}

	files: [dynamic]string
	defer {
		for f in files do delete(f)
		delete(files)
	}
	bad := 0
	for path in (paths if len(paths) > 0 else []string{"."}) {
		if os.is_directory(path) {
			find_scripts(path, &files)
		} else if os.exists(path) {
			append(&files, strings.clone(path))
		} else {
			fmt.eprintfln("loki: no file or folder '%s'", path)
			bad += 1
		}
	}

	changed := 0
	for path in files {
		defer free_all(context.temp_allocator)
		src, rerr := os.read_entire_file(path, context.temp_allocator)
		if rerr != nil {
			fmt.eprintfln("%s: can't be read: %s", path, os.error_string(rerr))
			bad += 1
			continue
		}
		source := strings.clone(string(src))
		defer delete(source)
		out, err := loki.format_source(source)
		defer delete(out)
		defer delete(err)
		if err != "" {
			// "3:14: ...": where it is in the file
			fmt.eprintfln("%s:%s", path, err)
			bad += 1
			continue
		}
		if out == source do continue
		if !check {
			if werr := os.write_entire_file(path, transmute([]u8)out); werr != nil {
				fmt.eprintfln("%s: can't be written: %s", path, os.error_string(werr))
				bad += 1
				continue
			}
		}
		fmt.println(path)
		changed += 1
	}
	fmt.printfln("%d of %d %s %s", changed, len(files), "script" if len(files) == 1 else "scripts", "would change" if check else "changed")
	return 1 if bad > 0 || check && changed > 0 else 0
}

// Not in folders like .git, and it doesn't follow links
@(private="file")
find_scripts :: proc(folder: string, files: ^[dynamic]string) {
	list, err := os.read_all_directory_by_path(folder, context.allocator)
	if err != nil {
		fmt.eprintfln("%s: can't be read: %s", folder, os.error_string(err))
		return
	}
	defer os.file_info_slice_delete(list, context.allocator)
	slice.sort_by(list, proc(a, b: os.File_Info) -> bool { return a.name < b.name })
	for f in list {
		path := strings.clone(f.name) if folder == "." else strings.concatenate({strings.trim_right(folder, "/\\"), "/", f.name})
		if f.type == .Directory {
			if !strings.has_prefix(f.name, ".") do find_scripts(path, files)
			delete(path)
		} else if f.type == .Regular && strings.has_suffix(f.name, ".loki") {
			append(files, path)
		} else {
			delete(path)
		}
	}
}
