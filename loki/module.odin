package loki

import "core:fmt"
import "core:mem"
import "core:os"
import "core:strings"

// ---------------------------------------------------------------------------
// Modules and imports
// ---------------------------------------------------------------------------
//
//     import "enemies";              ./enemies.loki, next to the importing file
//     import "ai/brains";            ./ai/brains.loki       -> brains.think(...)
//     import b "ai/brains";          the same, named b      -> b.think(...)
//     import "std:vec2";             <collection std>/vec2.loki
//
// Every file is a module named after its file name (or the alias). Its
// top-level names are reached as module.name, module.Type and
// module.Enum.Member. Inside a module its own names need no prefix. Every
// module also sees the built-in types and the preludes (the standard library
// and anything a host added with vm_add_prelude), but not the names of the
// script that imported it.
//
// Collections are named folders of reusable modules, like Odin's core: and
// vendor:. Hosts register them with vm_add_collection(vm, "std", "path").
//
// Each file is loaded once, however many modules import it, and import
// cycles are fine: all modules are compiled together. Globals are
// initialised dependencies first.

Module :: struct {
	key:        string,            // prefix of its names: "" for the main script and preludes
	path:       string,            // as used in error messages
	dir:        string,            // relative imports start here
	source:     string,
	toks:       [dynamic]Token,
	aliases:    map[string]string, // import name -> module key
	is_prelude: bool,
	virtual:    bool,              // registered with vm_add_module: not a file on disk
	state:      u8,                // 0 new, 1 loading, 2 loaded
}

// Reads a source file. Hosts can replace it (vm.read_file) to load scripts
// from an archive or from memory.
Read_File_Proc :: #type proc(path: string, allocator: mem.Allocator) -> (text: string, ok: bool)

default_read_file :: proc(path: string, allocator: mem.Allocator) -> (string, bool) {
	// Not libc.fopen: that doesn't take UTF-8 paths on Windows.
	data, err := os.read_entire_file(path, allocator)
	if err != nil {
		delete(data, allocator)
		return "", false
	}
	return string(data), true
}

// Adds a named folder of modules: `import "name:path/module";`
vm_add_collection :: proc(vm: ^VM, name: string, dir: string) {
	context.allocator = vm.allocator
	if old, ok := vm.collections[name]; ok do delete(old)
	vm.collections[strings.clone(name)] = strings.clone(dir)
}

// Registers a module held in memory, imported as `import "name:module";`
// like a file from a collection. Libraries use this to ship their script
// API in namespaces (loki_sdl3 adds "sdl:gpu", "sdl:audio", ...). The
// module's name is reserved: a script file with the same name gets another.
vm_add_module :: proc(vm: ^VM, path: string, source: string, key := "") {
	context.allocator = vm.allocator
	if old, ok := vm.modules[path]; ok {
		delete(old)
		vm.modules[path] = strings.clone(source)
	} else {
		kept := strings.clone(path)
		vm.modules[kept] = strings.clone(source)
		if vm.ext.adding do append(&vm.ext.modules, kept)
	}
	if key != "" {
		if oldk, ok := vm.module_keys[path]; ok {
			delete(oldk)
			vm.module_keys[path] = strings.clone(key)
		} else {
			vm.module_keys[strings.clone(path)] = strings.clone(key)
		}
	}
}

// Paths of every file the loaded program was built from (the main script
// and all its imports, but not in-memory modules), for hosts that reload
// when any of them changes.
// Borrowed: valid until the next vm_load.
vm_source_files :: proc(vm: ^VM) -> []string {
	if vm.prog == nil do return nil
	return vm.prog.files[:]
}

// --- paths (kept simple and OS-agnostic: '/' and '\' both work) ---------------

@(private)
path_norm :: proc(p: string) -> string {
	s, _ := strings.replace_all(p, "\\", "/", context.temp_allocator)
	absolute := strings.has_prefix(s, "/")
	parts := strings.split(s, "/", context.temp_allocator)
	out := make([dynamic]string, context.temp_allocator)
	for part in parts {
		switch part {
		case "", ".":
			continue
		case "..":
			if len(out) > 0 && out[len(out) - 1] != ".." {
				pop(&out)
				continue
			}
		}
		append(&out, part)
	}
	joined := strings.join(out[:], "/", context.temp_allocator)
	if absolute do return fmt.aprintf("/%s", joined)
	if joined == "" do return strings.clone(".")
	return strings.clone(joined)
}

@(private)
path_is_abs :: proc(p: string) -> bool {
	return strings.has_prefix(p, "/") || strings.has_prefix(p, "\\") || (len(p) >= 2 && p[1] == ':')
}

@(private)
path_dir :: proc(p: string) -> string {
	s := path_norm(p)
	i := strings.last_index_byte(s, '/')
	if i < 0 do return "."
	if i == 0 do return "/"
	return s[:i]
}

@(private)
path_join :: proc(dir, rel: string) -> string {
	if path_is_abs(rel) || dir == "" || dir == "." do return path_norm(rel)
	return path_norm(fmt.tprintf("%s/%s", dir, rel))
}

@(private)
path_stem :: proc(p: string) -> string {
	s := path_norm(p)
	if i := strings.last_index_byte(s, '/'); i >= 0 do s = s[i + 1:]
	if i := strings.last_index_byte(s, '.'); i > 0 do s = s[:i]
	return s
}

@(private)
is_identifier :: proc(s: string) -> bool {
	if len(s) == 0 || !is_alpha(s[0]) do return false
	for c in transmute([]u8)s {
		if !is_alpha(c) && !is_digit(c) do return false
	}
	_, reserved := keyword_kind(s)
	return !reserved
}

// --- loading --------------------------------------------------------------------------

@(private)
Loader :: struct {
	vm:      ^VM,
	by_path: map[string]^Module,
	keys:    map[string]bool,
	order:   [dynamic]^Module, // dependencies before the modules that import them
	err:     string,
}

@(private)
resolve_import :: proc(l: ^Loader, from: ^Module, spec: string) -> (path: string, err: string) {
	p := spec
	// in-memory modules: "sdl:gpu"; inside one, "audio" means "sdl:audio"
	if from.virtual && strings.index_byte(p, ':') < 0 {
		// from the folder of the module that asks: "std:2d/camera2d" gets "physics2d" from std:2d/
		root := strings.index_byte(from.path, ':') + 1
		dir := from.path[:max(root, strings.last_index_byte(from.path, '/') + 1)]
		p = strings.trim_prefix(p, "./")
		for strings.has_prefix(p, "../") && len(dir) > root {
			p = p[3:]
			dir = dir[:max(root, strings.last_index_byte(dir[:len(dir) - 1], '/') + 1)]
		}
		p = fmt.aprintf("%s%s", dir, p)
	}
	if v := strings.trim_suffix(p, ".loki"); v in l.vm.modules do return strings.clone(v), ""
	if from.virtual {
		return "", fmt.aprintf("no module \"%s\" (in-memory modules can only import each other)", p)
	}
	if colon := strings.index_byte(p, ':'); colon > 1 { // "std:vec2" (not "C:\...")
		name := p[:colon]
		dir, ok := l.vm.collections[name]
		if !ok {
			return "", fmt.aprintf("unknown collection '%s' in import \"%s\" (the host adds collections with vm_add_collection)", name, spec)
		}
		p = path_join(dir, p[colon + 1:])
	} else {
		p = path_join(from.dir, p)
	}
	if !strings.has_suffix(p, ".loki") do p = fmt.aprintf("%s.loki", p)
	return p, ""
}

@(private)
load_tokens :: proc(l: ^Loader, m: ^Module) -> bool {
	toks, err := tokenize(m.source, m.path)
	if err != "" {
		l.err = err
		return false
	}
	m.toks = toks
	return true
}

// Loads `m`'s imports (recursively), then appends `m` to the order.
@(private)
visit_module :: proc(l: ^Loader, m: ^Module) -> bool {
	m.state = 1
	if !load_tokens(l, m) do return false
	toks := m.toks[:]
	for i := 0; i < len(toks); i += 1 {
		if toks[i].kind != .K_Import do continue
		line := toks[i].line
		j := i + 1
		alias := ""
		if j < len(toks) && toks[j].kind == .Ident {
			alias = toks[j].text
			j += 1
		}
		if j >= len(toks) || toks[j].kind != .String {
			l.err = fmt.aprintf("%s:%d: expected a module path in quotes after 'import'", m.path, line)
			return false
		}
		spec := toks[j].text
		path, perr := resolve_import(l, m, spec)
		if perr != "" {
			l.err = fmt.aprintf("%s:%d: %s", m.path, line, perr)
			return false
		}
		if alias == "" {
			alias = virtual_key(path) if path in l.vm.modules else path_stem(path)
			if !is_identifier(alias) {
				l.err = fmt.aprintf("%s:%d: '%s' can't be a module name (it isn't an identifier, or is a reserved word); import it with one: import name \"%s\";", m.path, line, alias, spec)
				return false
			}
		}
		if alias in m.aliases {
			l.err = fmt.aprintf("%s:%d: '%s' is already imported in this file (use another name: import other \"%s\";)", m.path, line, alias, spec)
			return false
		}

		dep, seen := l.by_path[path]
		if !seen && path in l.vm.modules {
			dep = new(Module)
			dep.path = path
			dep.source = l.vm.modules[path]
			dep.virtual = true
			dep.key = module_internal_key(l.vm, path) // reserved in load_modules
			l.by_path[path] = dep
		} else if !seen {
			text: string
			real, ok := path, true
			if l.vm.read_file == default_read_file do real, ok = import_path(l.vm, path)
			if !ok {
				l.err = fmt.aprintf("%s:%d: can't import \"%s\": this script may not use %s", m.path, line, spec, path)
				return false
			}
			text, ok = l.vm.read_file(real, context.allocator)
			if !ok {
				l.err = fmt.aprintf("%s:%d: can't read module \"%s\" (looked for %s)", m.path, line, spec, path)
				return false
			}
			dep = new(Module)
			dep.path = path
			dep.dir = path_dir(path)
			dep.source = text
			// key: the file name, made unique if two folders hold the same name
			key := path_stem(path)
			if !is_identifier(key) do key = "module"
			base := key
			for n := 2; true; n += 1 {
				if !(key in l.keys) do break
				key = fmt.aprintf("%s_%d", base, n)
			}
			l.keys[key] = true
			dep.key = key
			l.by_path[path] = dep
		}
		m.aliases[alias] = dep.key
		if dep.state == 0 {
			if !visit_module(l, dep) do return false
		}
		// state 1 means an import cycle: fine, it's already being loaded
	}
	m.state = 2
	append(&l.order, m)
	return true
}

// Builds the module list for a program: the main script and everything it
// imports, dependencies first. Runs in the program arena.
@(private)
load_modules :: proc(vm: ^VM, source: string, file: string) -> (order: [dynamic]^Module, err: string) {
	l := Loader{vm = vm}
	// in-memory modules keep their own names, so natives can find their types
	for path in vm.modules do l.keys[module_internal_key(vm, path)] = true
	root := new(Module)
	root.path = file
	root.dir = path_dir(file)
	root.source = source
	root.key = ""
	l.by_path[path_norm(file)] = root
	if !visit_module(&l, root) do return nil, l.err
	return l.order, ""
}

// "sdl:ai/brains" -> "brains"
@(private)
virtual_key :: proc(path: string) -> string {
	rest := path[strings.index_byte(path, ':') + 1:]
	if i := strings.last_index_byte(rest, '/'); i >= 0 do rest = rest[i + 1:]
	return rest
}

@(private)
module_internal_key :: proc(vm: ^VM, path: string) -> string {
	if k, ok := vm.module_keys[path]; ok do return k
	return virtual_key(path)
}

// Records every type a module declares, by full name, so the parser can
// recognise `vec2.Vec2 v;` and `Vec2 v;` before reaching the declarations.
@(private)
collect_type_names :: proc(m: ^Module, type_names, prelude_types: ^map[string]bool) {
	add :: proc(m: ^Module, name: string, type_names, prelude_types: ^map[string]bool) {
		full := name if m.key == "" else fmt.aprintf("%s.%s", m.key, name)
		type_names^[full] = true
		if m.is_prelude do prelude_types^[name] = true
	}
	toks := m.toks[:]
	for i in 0 ..< len(toks) - 1 {
		k := toks[i].kind
		if k == .K_Typedef { // an error, but let that be the first one
			for j := i + 1; j < len(toks); j += 1 {
				if toks[j].kind == .Semi || toks[j].kind == .EOF {
					if toks[j - 1].kind == .Ident do add(m, toks[j - 1].text, type_names, prelude_types)
					break
				}
			}
		}
		// signature Ret Name(...);   signature Ret Name<T>(...);   alias Name = Type;
		if k == .Ident && (i == 0 || toks[i - 1].kind == .Semi || toks[i - 1].kind == .RBrace) {
			switch toks[i].text {
			case "alias":
				if toks[i + 1].kind == .Ident && toks[i + 2].kind == .Eq do add(m, toks[i + 1].text, type_names, prelude_types)
			case "signature":
				if j := signature_name_at(toks, i); j > 0 do add(m, toks[j].text, type_names, prelude_types)
			}
		}
		if (k == .K_Class || k == .K_Struct || k == .K_Interface || k == .K_Enum || k == .K_Union) && toks[i + 1].kind == .Ident {
			add(m, toks[i + 1].text, type_names, prelude_types)
		}
	}
}

// The token with the name in `signature Ret Name(...);` at i, or 0 if that isn't
// one: an identifier with `(` or `<...>(` after it, where the `)` ends the statement.
@(private)
signature_name_at :: proc(toks: []Token, i: int) -> int {
	if toks[i + 1].kind != .Ident && toks[i + 1].kind != .K_Map do return 0
	depth := 0
	open := 0 // the last '(' outside of any other
	for j := i + 1; j < len(toks); j += 1 {
		#partial switch toks[j].kind {
		case .LParen:
			if depth == 0 do open = j
			depth += 1
		case .RParen: depth -= 1
		case .Semi:
			if open == 0 || toks[j - 1].kind != .RParen do return 0
			k := open - 1
			if toks[k].kind == .Gt {
				for k > i && toks[k].kind != .Lt do k -= 1
				k -= 1
			}
			return k if k > i + 1 && toks[k].kind == .Ident else 0
		case .LBrace, .RBrace, .Eq, .EOF: return 0
		}
	}
	return 0
}
