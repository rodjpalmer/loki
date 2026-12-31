// loki -symbols: emits a JSON summary of compiled types, functions, globals,
// modules, aliases, tests, and warnings for editor tooling (tools/vscode-loki).
package main

import "core:fmt"
import "core:strings"
import loki "../../loki"

@(private="file")
write_json_str :: proc(b: ^strings.Builder, s: string) {
	strings.write_byte(b, '"')
	for i := 0; i < len(s); i += 1 {
		c := s[i]
		switch c {
		case '"':  strings.write_string(b, `\"`)
		case '\\': strings.write_string(b, `\\`)
		case '\b': strings.write_string(b, `\b`)
		case '\f': strings.write_string(b, `\f`)
		case '\n': strings.write_string(b, `\n`)
		case '\r': strings.write_string(b, `\r`)
		case '\t': strings.write_string(b, `\t`)
		case:
			if c < 0x20 {
				fmt.sbprintf(b, `\u%04x`, int(c))
			} else {
				strings.write_byte(b, c)
			}
		}
	}
	strings.write_byte(b, '"')
}

@(private="file")
split_qualified :: proc(full: string) -> (mod, short: string) {
	dot := strings.index_byte(full, '.')
	if dot < 0 do return "", full
	return full[:dot], full[dot + 1:]
}

@(private="file")
write_param_list :: proc(b: ^strings.Builder, params: []^loki.Type, decl: ^loki.Func_Decl, defaults: []^loki.Node, has_owner: bool) {
	strings.write_byte(b, '[')
	for p, pi in params {
		if pi > 0 do strings.write_byte(b, ',')
		pname := ""
		if decl != nil {
			di := pi - 1 if has_owner else pi
			if di >= 0 && di < len(decl.params) {
				pname = decl.params[di].name
			} else if has_owner && pi == 0 {
				pname = "this"
			}
		}
		has_def := pi < len(defaults) && defaults[pi] != nil
		strings.write_string(b, `{"name":`)
		write_json_str(b, pname)
		strings.write_string(b, `,"type":`)
		write_json_str(b, loki.type_name(p))
		strings.write_string(b, `,"hasDefault":`)
		strings.write_string(b, "true" if has_def else "false")
		strings.write_byte(b, '}')
	}
	strings.write_byte(b, ']')
}

@(private="file")
func_signature :: proc(name: string, params: []^loki.Type, ret: ^loki.Type, decl: ^loki.Func_Decl, defaults: []^loki.Node, has_owner: bool) -> string {
	sb := strings.builder_make(context.temp_allocator)
	strings.write_string(&sb, loki.type_name(ret))
	strings.write_byte(&sb, ' ')
	strings.write_string(&sb, name)
	strings.write_byte(&sb, '(')
	start := 1 if has_owner && len(params) > 0 else 0
	for i := start; i < len(params); i += 1 {
		if i > start do strings.write_string(&sb, ", ")
		strings.write_string(&sb, loki.type_name(params[i]))
		if decl != nil {
			di := i - 1 if has_owner else i
			if di >= 0 && di < len(decl.params) && decl.params[di].name != "" {
				strings.write_byte(&sb, ' ')
				strings.write_string(&sb, decl.params[di].name)
			}
		}
		if i < len(defaults) && defaults[i] != nil {
			strings.write_string(&sb, " = ...")
		}
	}
	strings.write_byte(&sb, ')')
	return strings.to_string(sb)
}

@(private="file")
layout_name :: proc(l: loki.Struct_Layout) -> string {
	switch l {
	case .Ref:    return "ref"
	case .Inline: return "inline"
	case .Pod:    return "pod"
	case .Heap:   return "heap"
	}
	return "heap"
}

dump_symbols :: proc(vm: ^loki.VM, script: string) -> int {
	prog := vm.prog
	b := strings.builder_make(context.allocator)
	defer strings.builder_destroy(&b)

	strings.write_string(&b, `{"file":`)
	write_json_str(&b, script)

	// files
	strings.write_string(&b, `,"files":[`)
	for f, i in loki.vm_source_files(vm) {
		if i > 0 do strings.write_byte(&b, ',')
		real, _ := loki.vm_source_path(vm, f)
		strings.write_string(&b, `{"path":`)
		write_json_str(&b, f)
		strings.write_string(&b, `,"realPath":`)
		write_json_str(&b, real)
		strings.write_byte(&b, '}')
	}
	strings.write_byte(&b, ']')

	// modules
	strings.write_string(&b, `,"modules":[`)
	if prog != nil {
		for m, i in prog.modules {
			if i > 0 do strings.write_byte(&b, ',')
			real := ""
			if !m.virtual {
				real, _ = loki.vm_source_path(vm, m.path)
			}
			strings.write_string(&b, `{"key":`)
			write_json_str(&b, m.key)
			strings.write_string(&b, `,"path":`)
			write_json_str(&b, m.path)
			strings.write_string(&b, `,"realPath":`)
			write_json_str(&b, real)
			strings.write_string(&b, `,"virtual":`)
			strings.write_string(&b, "true" if m.virtual else "false")
			strings.write_byte(&b, '}')
		}
	}
	strings.write_byte(&b, ']')

	// aliases
	strings.write_string(&b, `,"aliases":{`)
	if prog != nil {
		first := true
		for alias, target in prog.root_aliases {
			if !first do strings.write_byte(&b, ',')
			first = false
			write_json_str(&b, alias)
			strings.write_byte(&b, ':')
			write_json_str(&b, target)
		}
	}
	strings.write_byte(&b, '}')

	// types
	strings.write_string(&b, `,"types":[`)
	if prog != nil {
		first_t := true
		for t in prog.types {
			if t.kind != .Struct && t.kind != .Interface && t.kind != .Enum do continue
			if t.name == "Any" || strings.has_prefix(t.name, "__") || strings.contains_rune(t.name, '<') do continue
			if !first_t do strings.write_byte(&b, ',')
			first_t = false

			mod, short := split_qualified(t.name)
			kind_s := "struct" if t.is_value else "class"
			if t.kind == .Interface do kind_s = "interface"
			if t.kind == .Enum do kind_s = "enum"

			strings.write_string(&b, `{"name":`)
			write_json_str(&b, t.name)
			strings.write_string(&b, `,"shortName":`)
			write_json_str(&b, short)
			strings.write_string(&b, `,"module":`)
			write_json_str(&b, mod)
			strings.write_string(&b, `,"kind":`)
			write_json_str(&b, kind_s)
			strings.write_string(&b, `,"isValue":`)
			strings.write_string(&b, "true" if t.is_value else "false")
			strings.write_string(&b, `,"layout":`)
			write_json_str(&b, layout_name(t.layout))
			fmt.sbprintf(&b, `,"byteSize":%d`, t.byte_size)
			strings.write_string(&b, `,"file":`)
			write_json_str(&b, t.file)
			fmt.sbprintf(&b, `,"line":%d`, t.line)
			strings.write_string(&b, `,"isPrelude":`)
			strings.write_string(&b, "true" if t.name in prog.prelude_names else "false")

			strings.write_string(&b, `,"fields":[`)
			for fld, fi in t.fields {
				if fi > 0 do strings.write_byte(&b, ',')
				strings.write_string(&b, `{"name":`)
				write_json_str(&b, fld.name)
				strings.write_string(&b, `,"type":`)
				write_json_str(&b, loki.type_name(fld.type))
				strings.write_byte(&b, '}')
			}
			strings.write_byte(&b, ']')

			strings.write_string(&b, `,"methods":[`)
			for m, mi in t.methods {
				if mi > 0 do strings.write_byte(&b, ',')
				mdecl: ^loki.Func_Decl
				mfile := t.file
				mline := 0
				mjit := false
				mjit_why := ""
				has_owner := false
				if m.func != nil {
					mdecl = m.func.decl
					if m.func.file != "" do mfile = m.func.file
					if mdecl != nil do mline = mdecl.line
					mjit = m.func.jit != nil
					mjit_why = m.func.jit_why
					has_owner = m.func.owner != nil
				}
				msig := func_signature(m.name, m.params[:], m.ret, mdecl, m.defaults[:], has_owner)
				strings.write_string(&b, `{"name":`)
				write_json_str(&b, m.name)
				strings.write_string(&b, `,"signature":`)
				write_json_str(&b, msig)
				strings.write_string(&b, `,"params":`)
				write_param_list(&b, m.params[:], mdecl, m.defaults[:], has_owner)
				strings.write_string(&b, `,"ret":`)
				write_json_str(&b, loki.type_name(m.ret))
				strings.write_string(&b, `,"file":`)
				write_json_str(&b, mfile)
				fmt.sbprintf(&b, `,"line":%d,"jit":`, mline)
				strings.write_string(&b, "true" if mjit else "false")
				strings.write_string(&b, `,"jitWhy":`)
				write_json_str(&b, mjit_why)
				strings.write_byte(&b, '}')
			}
			strings.write_byte(&b, ']')

			strings.write_string(&b, `,"enumValues":[`)
			for en, ei in t.enum_names {
				if ei > 0 do strings.write_byte(&b, ',')
				ev := t.enum_vals[ei] if ei < len(t.enum_vals) else 0
				strings.write_string(&b, `{"name":`)
				write_json_str(&b, en)
				fmt.sbprintf(&b, `,"value":%d,"description":`, ev)
				write_json_str(&b, loki.as_string(t.enum_texts[ei]))
				strings.write_byte(&b, '}')
			}
			strings.write_byte(&b, ']')

			strings.write_byte(&b, '}')
		}
	}
	strings.write_byte(&b, ']')

	// funcs
	strings.write_string(&b, `,"funcs":[`)
	if prog != nil {
		first_f := true
		for f in prog.funcs {
			if f.is_lambda || f.owner != nil do continue
			if strings.has_prefix(f.name, "__") || strings.contains_rune(f.name, '<') || strings.contains(f.name, "__") do continue
			if !first_f do strings.write_byte(&b, ',')
			first_f = false

			mod, short := split_qualified(f.name)
			fline := f.decl.line if f.decl != nil else 0
			is_prelude := f.name in prog.prelude_names || (f.decl != nil && f.decl.module != nil && f.decl.module.is_prelude)
			sig := func_signature(short, f.params[:], f.ret, f.decl, f.defaults[:], false)

			strings.write_string(&b, `{"name":`)
			write_json_str(&b, f.name)
			strings.write_string(&b, `,"shortName":`)
			write_json_str(&b, short)
			strings.write_string(&b, `,"module":`)
			write_json_str(&b, mod)
			strings.write_string(&b, `,"signature":`)
			write_json_str(&b, sig)
			strings.write_string(&b, `,"params":`)
			write_param_list(&b, f.params[:], f.decl, f.defaults[:], false)
			strings.write_string(&b, `,"ret":`)
			write_json_str(&b, loki.type_name(f.ret))
			strings.write_string(&b, `,"file":`)
			write_json_str(&b, f.file)
			fmt.sbprintf(&b, `,"line":%d,"isNative":`, fline)
			strings.write_string(&b, "true" if f.native != nil else "false")
			strings.write_string(&b, `,"isPrelude":`)
			strings.write_string(&b, "true" if is_prelude else "false")
			strings.write_string(&b, `,"jit":`)
			strings.write_string(&b, "true" if f.jit != nil else "false")
			strings.write_string(&b, `,"jitWhy":`)
			write_json_str(&b, f.jit_why)
			strings.write_byte(&b, '}')
		}
	}
	strings.write_byte(&b, ']')

	// globals
	strings.write_string(&b, `,"globals":[`)
	if prog != nil {
		for gi, i in prog.globals {
			if i > 0 do strings.write_byte(&b, ',')
			mod, short := split_qualified(gi.name)
			strings.write_string(&b, `{"name":`)
			write_json_str(&b, gi.name)
			strings.write_string(&b, `,"shortName":`)
			write_json_str(&b, short)
			strings.write_string(&b, `,"module":`)
			write_json_str(&b, mod)
			strings.write_string(&b, `,"type":`)
			write_json_str(&b, loki.type_name(gi.type))
			strings.write_string(&b, `,"isConst":`)
			strings.write_string(&b, "true" if gi.is_const else "false")
			strings.write_string(&b, `,"file":`)
			write_json_str(&b, gi.file)
			fmt.sbprintf(&b, `,"line":%d,"isPrelude":`, gi.line)
			strings.write_string(&b, "true" if gi.name in prog.prelude_names else "false")
			strings.write_byte(&b, '}')
		}
	}
	strings.write_byte(&b, ']')

	// tests
	strings.write_string(&b, `,"tests":[`)
	if prog != nil {
		for ti, i in prog.tests {
			if i > 0 do strings.write_byte(&b, ',')
			tfile := ""
			tline := 0
			if ti.func != nil {
				tfile = ti.func.file
				if ti.func.decl != nil {
					tline = ti.func.decl.line
				} else if len(ti.func.lines) > 0 {
					tline = int(ti.func.lines[0])
				}
			}
			strings.write_string(&b, `{"name":`)
			write_json_str(&b, ti.name)
			strings.write_string(&b, `,"file":`)
			write_json_str(&b, tfile)
			fmt.sbprintf(&b, `,"line":%d}`, tline)
		}
	}
	strings.write_byte(&b, ']')

	// warnings
	strings.write_string(&b, `,"warnings":[`)
	for w, i in loki.vm_warnings(vm) {
		if i > 0 do strings.write_byte(&b, ',')
		write_json_str(&b, w)
	}
	strings.write_string(&b, "]}\n")

	fmt.print(strings.to_string(b))
	return 0
}
