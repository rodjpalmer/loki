package loki

import "core:fmt"
import "core:strings"

// ---------------------------------------------------------------------------
// Compiler: type checks the AST and emits bytecode in a single walk.
// ---------------------------------------------------------------------------

@(private)
Local :: struct {
	slot:     int,
	type:     ^Type,
	is_const: bool,
	is_param: bool,
}

@(private)
Slice_Param_Mut :: struct {
	slot:   int,
	name:   string,
	method: string,
	line:   int,
	saved:  bool, // true if the mutated slice header escaped (returned or stored)
}

@(private)
Scope :: struct {
	names:      map[string]Local,
	start_slot: int,
	defers:     [dynamic]^Node,
}

@(private)
Loop_Ctx :: struct {
	breaks:      [dynamic]int,
	continues:   [dynamic]int,
	is_match:   bool, // `break` leaves a match; `continue` passes through it
	handlers:    int,  // how many `catch` handlers it is inside of
	mark:        int,  // inside one: the slot of its Mark; else -1
	scope_depth: int,  // len(c.scopes) when the loop started, for defer unwinding
}

// Where an assignment goes. lv_prepare emits the container (nothing for
// variables, the object for fields, object + index for elements).
@(private)
LValue_Kind :: enum u8 { Local, Global, Field, Iface_Field, Index, Index_Local, Map_Index, Value_Field, Value_Index }

@(private)
LValue :: struct {
	kind:   LValue_Kind,
	slot:   int,     // local slot, global index, field index or name index
	type:   ^Type,
	parent: ^LValue, // for .Value_Field: the assignable container holding the value struct
}

// A variable a lambda copies from an enclosing function when it is created.
@(private)
Capture :: struct {
	name:       string,
	type:       ^Type,
	from_local: bool, // parent's local slot, or the parent's own capture
	slot:       int,
}

// The per-function part of the compiler, saved while a lambda is compiled.
@(private)
Fn_State :: struct {
	fn:           ^Func,
	scopes:       [dynamic]Scope,
	slot_prim:    [dynamic]bool,
	slot_types:   [dynamic]^Type, // nil: a temporary, or a Mark
	slice_muts:   [dynamic]Slice_Param_Mut,
	escape_depth: int,
	next_slot:    int,
	loops:        [dynamic]Loop_Ctx,
	this_type:    ^Type,
	this_slot:    int,
	captures:     [dynamic]Capture,
	is_lambda:    bool,
	line:         int,
	handlers:  int,
	in_defer:  int,
	gen:           ^Generator,
	deep_handlers: int,
}

// A monomorphized generic function or method body queued for Pass 4.
@(private)
Pending_Func :: struct {
	fn:       ^Func,
	type_env: map[string]^Type,
}

@(private)
Compiler :: struct {
	vm:        ^VM,
	prog:      ^Program,
	err:       string,
	failed:    bool,
	fn:        ^Func,
	scopes:       [dynamic]Scope,
	slot_prim:    [dynamic]bool,
	slot_types:   [dynamic]^Type, // nil: a temporary, or a Mark
	slice_muts:   [dynamic]Slice_Param_Mut,
	escape_depth: int,
	next_slot:    int,
	loops:     [dynamic]Loop_Ctx,
	handlers:  int, // `catch (e) { ... }` blocks being compiled: values of an unfinished
	                // expression may be on the stack below their statements
	in_defer:  int, // > 0 while compiling a deferred statement (forbids return/break/continue)
	gen:           ^Generator, // the generator whose body this is (generator.odin)
	whole:         ^Node,      // the expression that a statement starts with an empty stack
	deep_handlers: int,        // `catch` blocks with something of an expression below them
	this_type: ^Type,
	this_slot: int, // -1 outside methods (and inside lambdas: `this` is captured)
	file:      string,
	line:      int,
	mod:       ^Module, // module of the code being compiled (nil/"" key: main script)

	// lambdas
	captures:     [dynamic]Capture,
	is_lambda:    bool,
	outer:        [dynamic]Fn_State, // enclosing functions, innermost last
	lambda_count: int,

	// generics (compile-time monomorphization)
	generic_structs: map[string]^Struct_Decl,
	generic_ifaces:  map[string]^Iface_Decl,
	generic_funcs:   map[string]^Func_Decl,
	generic_sigs:    map[string]^Typedef_Decl, // signature Ret Name<T>(Params);
	aliases:         map[string]^Typedef_Decl, // alias and signature: resolved when first needed
	iface_decls:     map[^Type]^Iface_Decl,
	method_types:    [dynamic]^Func_Decl,      // the interface methods whose types are being resolved
	t_infer:         ^Type,                    // the result of a lambda that its body decides
	type_env:        map[string]^Type,
	inst_structs:    [dynamic]^Type,
	pending_bodies:  [dynamic]Pending_Func,
	layouts_done:    bool,
}

compile_program :: proc(vm: ^VM, prog: ^Program, ast: ^File_AST, file: string) -> string {
	c := Compiler{vm = vm, prog = prog, this_slot = -1, file = file}

	// Pass 1: declare all named types (concrete types in prog, generic templates in c).
	for sd in ast.structs {
		if _, exists := prog.type_by_name[sd.name]; exists || sd.name in c.generic_structs || sd.name in c.generic_ifaces {
			c_error(&c, sd.line, "type '%s' is already declared", sd.name)
			continue
		}
		if len(sd.type_params) > 0 {
			c.generic_structs[sd.name] = sd
			continue
		}
		t := program_add_type(prog, .Struct, sd.name)
		t.is_value = sd.is_value
		t.file = sd.file
		t.line = sd.line
	}
	for id in ast.ifaces {
		if _, exists := prog.type_by_name[id.name]; exists || id.name in c.generic_structs || id.name in c.generic_ifaces {
			c_error(&c, id.line, "type '%s' is already declared", id.name)
			continue
		}
		if len(id.type_params) > 0 {
			c.generic_ifaces[id.name] = id
			continue
		}
		t := program_add_type(prog, .Interface, id.name)
		t.file = id.file
		t.line = id.line
		c.iface_decls[t] = id
	}
	for ed in ast.enums {
		if _, exists := prog.type_by_name[ed.name]; exists || ed.name in c.generic_structs || ed.name in c.generic_ifaces {
			c_error(&c, ed.line, "type '%s' is already declared", ed.name)
			continue
		}
		t := program_add_type(prog, .Enum, ed.name)
		t.file = ed.file
		t.line = ed.line
		t.byte_size = 8
		t.byte_align = 8
		next: i64 = 0
		for m in ed.members {
			if _, dup := enum_value(t, m.name); dup {
				c_error(&c, m.line, "duplicate enum member '%s.%s'", ed.name, m.name)
			}
			v := m.value if m.has_value else next
			enum_add(t, m.name, v, m.has_text, m.text)
			next = v + 1
		}
		if len(ed.members) == 0 do c_error(&c, ed.line, "enum '%s' has no members", ed.name)
	}
	for ud in ast.unions {
		if _, exists := prog.type_by_name[ud.name]; exists || ud.name in c.generic_structs || ud.name in c.generic_ifaces {
			c_error(&c, ud.line, "type '%s' is already declared", ud.name)
			continue
		}
		t := program_add_type(prog, .Union, ud.name)
		t.is_value = true
		t.layout = .Heap
		t.file = ud.file
		t.line = ud.line
		t.byte_align = 8
	}
	// alias and signature: these may use any other type, also ones that come later
	for td in ast.typedefs {
		c.file = td.file
		if _, exists := prog.type_by_name[td.name]; exists || td.name in c.generic_structs || td.name in c.generic_ifaces ||
		   td.name in c.aliases || td.name in c.generic_sigs {
			c_error(&c, td.line, "type '%s' is already declared", td.name)
			continue
		}
		if len(td.type_params) > 0 do c.generic_sigs[td.name] = td
		else do c.aliases[td.name] = td
	}
	for td in ast.typedefs do if len(td.type_params) == 0 do resolve_alias(&c, td)
	c.file = file
	if c.failed do return c.err
	prog.t_error = prog.type_by_name["Error"]

	// Pass 2: fields, method signatures, interfaces, and function signatures.
	// Classes are references (may be recursive); value structs are checked for cycles below.
	for sd in ast.structs {
		if len(sd.type_params) > 0 do continue
		t := prog.type_by_name[sd.name]
		c.file = sd.file
		c.mod = sd.module
		for f in sd.fields {
			ft := resolve_field_type(&c, f.texpr, t)
			if ft.kind == .Void do c_error(&c, f.line, "field '%s' cannot be void", f.name)
			if field_index(t, f.name) >= 0 do c_error(&c, f.line, "duplicate field '%s'", f.name)
			append(&t.fields, Field{name = f.name, type = ft, tags = f.tags[:]})
		}
	}
	for sd in ast.structs {
		if len(sd.type_params) > 0 do continue
		t := prog.type_by_name[sd.name]
		c.file = sd.file
		c.mod = sd.module
		for fd in sd.methods {
			if field_index(t, fd.name) >= 0 || find_method(t, fd.name) != nil || find_generic_method(t, fd.name) != nil {
				c_error(&c, fd.line, "'%s' is already a member of '%s'", fd.name, sd.name)
			}
			if len(fd.type_params) > 0 {
				append(&t.generic_methods, fd)
				continue
			}
			f := make_func(&c, fd, fmt.aprintf("%s.%s", sd.name, fd.name))
			f.owner = t
			append(&t.methods, Method{name = fd.name, func = f, params = f.params[:], defaults = f.defaults[:], ret = f.ret})
		}
	}
	for id in ast.ifaces {
		if len(id.type_params) > 0 do continue
		t := prog.type_by_name[id.name]
		c.file = id.file
		c.mod = id.module
		for f in id.fields {
			append(&t.fields, Field{name = f.name, type = resolve_type(&c, f.texpr)})
		}
		for fd in id.methods {
			append(&t.methods, iface_method(&c, id, fd))
		}
	}
	for ud in ast.unions {
		if _, ok := prog.type_by_name[ud.name]; !ok do continue
		u := prog.type_by_name[ud.name]
		if u.kind != .Union || u.file != ud.file || u.line != ud.line do continue
		if len(u.union_variants) > 0 do continue
		c.file = ud.file
		c.mod = ud.module
		append(&u.fields, Field{name = "$tag", type = prog.t_int})
		append(&u.fields, Field{name = "$payload", type = prog.t_any})
		seen_variants := make(map[string]bool, context.temp_allocator)
		for v, vi in ud.variants {
			if seen_variants[v.name] {
				c_error(&c, v.line, "duplicate union variant '%s.%s'", ud.name, v.name)
				continue
			}
			seen_variants[v.name] = true
			payload_name := fmt.aprintf("%s.%s", ud.name, v.name)
			if _, exists := prog.type_by_name[payload_name]; exists {
				c_error(&c, v.line, "union payload type '%s' conflicts with an existing type", payload_name)
				continue
			}
			pt := program_add_type(prog, .Struct, payload_name)
			pt.is_value = true
			pt.layout = .Inline
			pt.file = ud.file
			pt.line = v.line
			pt.union_owner = u
			pt.union_variant = vi
			seen_fields := make(map[string]bool, context.temp_allocator)
			for f in v.fields {
				ft := resolve_type(&c, f.texpr)
				if ft.kind == .Void do c_error(&c, f.line, "union payload field '%s' cannot be void", f.name)
				if seen_fields[f.name] {
					c_error(&c, f.line, "duplicate payload field '%s' in union variant '%s.%s'", f.name, ud.name, v.name)
				}
				seen_fields[f.name] = true
				append(&pt.fields, Field{name = f.name, type = ft})
			}
			append(&u.union_variants, Union_Variant{name = v.name, payload = pt, line = v.line})
			append(&c.inst_structs, pt)
		}
		if len(u.union_variants) == 0 do c_error(&c, ud.line, "union '%s' has no variants", ud.name)
	}
	for fd in ast.funcs {
		if old, exists := prog.func_by_name[fd.name]; exists {
			c.file = fd.file
			if old.decl != nil && old.decl.module != nil && old.decl.module.is_prelude {
				c_error(&c, fd.line, "'%s' is already declared by the '%s' library this host loads; rename yours", fd.name, old.decl.file)
			} else {
				c_error(&c, fd.line, "function '%s' is already declared", fd.name)
			}
			continue
		}
		if _, exists := c.generic_funcs[fd.name]; exists {
			c.file = fd.file
			c_error(&c, fd.line, "function '%s' is already declared", fd.name)
			continue
		}
		if len(fd.type_params) > 0 {
			c.generic_funcs[fd.name] = fd
			if fd.module != nil && fd.module.is_prelude {
				prog.prelude_names[fd.name] = true
			}
			continue
		}
		c.file = fd.file
		c.mod = fd.module
		f := make_func(&c, fd, fd.name)
		prog.func_by_name[fd.name] = f
		if fd.module != nil && fd.module.is_prelude {
			prog.prelude_names[fd.name] = true
		}
		if fd.is_extern {
			// a native bound as "module.name" first, then by its plain name
			native, ok := vm.natives[fd.name]
			if !ok do native, ok = vm.natives[fd.native]
			if !ok {
				c_error(&c, fd.line, "extern '%s' has no host binding (call vm_bind before vm_load)", fd.name)
			}
			f.native = native.p
			f.native_safe = native.thread_safe
			f.native_guard = native.guard
		}
	}
	// Value structs cannot contain themselves directly or indirectly.
	if !c.failed {
		visit_state := make(map[^Type]u8, len(prog.types), context.temp_allocator)
		for sd in ast.structs {
			if len(sd.type_params) > 0 || !sd.is_value do continue
			t := prog.type_by_name[sd.name]
			c.file = sd.file
			check_val_cycle(&c, t, &visit_state, sd.line)
			if c.failed do break
		}
		if !c.failed {
			for i := 0; i < len(c.inst_structs); i += 1 {
				t := c.inst_structs[i]
				if !t.is_value do continue
				line := t.origin_decl.line if t.origin_decl != nil else 1
				if t.origin_decl != nil do c.file = t.origin_decl.file
				check_val_cycle(&c, t, &visit_state, line)
				if c.failed do break
			}
		}
	}
	// Compute POD packed byte layouts for value structs and fixed arrays (Inline <= 8B, Pod > 8B, Heap if ref fields).
	if !c.failed {
		laid_out := make(map[^Type]bool, len(prog.types), context.temp_allocator)
		for sd in ast.structs {
			if len(sd.type_params) > 0 do continue
			compute_type_layout(prog.type_by_name[sd.name], &laid_out)
		}
		for i := 0; i < len(c.inst_structs); i += 1 {
			compute_type_layout(c.inst_structs[i], &laid_out)
		}
		for _, fa in prog.fixed_types {
			compute_type_layout(fa, &laid_out)
		}
		c.layouts_done = true
	}
	if c.failed do return c.err

	// Pass 3: global initialisers run in a hidden __init function.
	init := new(Func)
	init.name = "__init"
	init.ret = prog.t_void
	init.file = file
	init.index = len(prog.funcs)
	append(&prog.funcs, init)
	prog.init = init
	begin_func(&c, init)
	for g in ast.globals do compile_global(&c, g)
	emit(&c, .Ret_Void)
	end_func(&c)

	// Pass 4: concrete function and method bodies, then monomorphized generic bodies.
	for i := 0; i < len(prog.funcs); i += 1 {
		f := prog.funcs[i]
		if f.decl == nil || f.decl.body == nil || f.is_lambda || f.is_inst do continue
		compile_func_body(&c, f)
	}
	for i := 0; i < len(c.pending_bodies); i += 1 {
		pf := c.pending_bodies[i]
		saved_env := c.type_env
		c.type_env = pf.type_env
		compile_func_body(&c, pf.fn)
		c.type_env = saved_env
		if c.failed do break
	}
	for td in ast.tests {
		if f, ok := prog.func_by_name[td.fdecl.name]; ok {
			append(&prog.tests, Test_Info{name = td.name, func = f})
		}
	}
	return c.err
}

@(private)
check_val_cycle :: proc(c: ^Compiler, t: ^Type, state: ^map[^Type]u8, line: int) {
	if state^[t] == 2 do return
	state^[t] = 1
	for f in t.fields {
		ft := f.type
		for ft.kind == .Fixed_Array do ft = ft.elem
		if is_value_struct(ft) {
			if state^[ft] == 1 {
				c_error(c, line, "value struct '%s' cannot contain itself (use 'class' or '%s[]' for recursive types)", t.name, t.name)
				return
			}
			check_val_cycle(c, ft, state, line)
			if c.failed do return
		}
	}
	state^[t] = 2
}

@(private)
compute_type_layout :: proc(t: ^Type, laid_out: ^map[^Type]bool) {
	if t == nil || laid_out^[t] do return
	laid_out^[t] = true
	if t.kind == .Fixed_Array {
		if t.elem.kind == .Struct || t.elem.kind == .Fixed_Array do compute_type_layout(t.elem, laid_out)
		if is_pod_type(t.elem) {
			t.byte_align = max(t.elem.byte_align, 1)
			t.byte_size  = t.elem.byte_size * t.array_len
			t.has_float  = t.elem.kind == .Float || t.elem.has_float
			t.layout     = .Inline if t.byte_size <= 8 else .Pod
		} else {
			t.layout = .Heap
		}
		return
	}
	if !t.is_value {
		t.layout = .Ref
		return
	}
	all_pod := true
	has_flt := false
	for f in t.fields {
		ft := f.type
		if ft.kind == .Struct || ft.kind == .Fixed_Array {
			compute_type_layout(ft, laid_out)
			if !is_pod_type(ft) {
				all_pod = false
				break
			}
			if ft.has_float do has_flt = true
		} else if is_pod_type(ft) {
			if ft.kind == .Float do has_flt = true
		} else {
			all_pod = false
			break
		}
	}
	if !all_pod {
		t.layout = .Heap
		return
	}
	off := 0
	max_align := 1
	for &f in t.fields {
		align := max(f.type.byte_align, 1)
		off = (off + align - 1) & ~(align - 1)
		f.byte_off = off
		off += f.type.byte_size
		if align > max_align do max_align = align
	}
	total := (off + max_align - 1) & ~(max_align - 1)
	t.byte_size = total
	t.byte_align = max_align
	t.has_float = has_flt
	t.layout = .Inline if total <= 8 else .Pod
}

// --- errors / emission ---------------------------------------------------------

@(private)
c_error :: proc(c: ^Compiler, line: int, format: string, args: ..any) {
	if c.failed do return
	c.failed = true
	file := c.file if c.file != "" else "script"
	c.err = fmt.aprintf("%s:%d: %s", file, line, fmt.tprintf(format, ..args))
}

@(private)
c_warn :: proc(c: ^Compiler, line: int, format: string, args: ..any) {
	if c.failed do return
	if c.mod != nil && (c.mod.is_prelude || c.mod.virtual) do return
	file := c.file if c.file != "" else "script"
	append(&c.prog.warnings, fmt.aprintf("%s:%d: warning: %s", file, line, fmt.tprintf(format, ..args)))
}

@(private)
check_slice_param_warnings :: proc(c: ^Compiler) {
	for m in c.slice_muts {
		if !m.saved {
			c_warn(c, m.line, "calling %s.%s() mutates only this function's copy of slice parameter '%s' (the caller's slice is unchanged); return '%s' or store the slice on a class", m.name, m.method, m.name, m.name)
		}
	}
}

@(private)
emit :: proc(c: ^Compiler, op: Op, a := 0, b := 0) -> int {
	append(&c.fn.code, Instr{op = op, a = i32(a), b = i32(b)})
	append(&c.fn.lines, i32(c.line))
	return len(c.fn.code) - 1
}

@(private)
here :: #force_inline proc(c: ^Compiler) -> int { return len(c.fn.code) }

@(private)
truncate :: proc(c: ^Compiler, at: int) {
	resize(&c.fn.code, at)
	resize(&c.fn.lines, at)
	for len(c.fn.type_hints) > 0 && c.fn.type_hints[len(c.fn.type_hints) - 1].pc > at do pop(&c.fn.type_hints)
}

// See Type_Hint.
@(private)
hint_type :: proc(c: ^Compiler, t: ^Type) {
	append(&c.fn.type_hints, Type_Hint{here(c), t})
}

@(private)
patch :: proc(c: ^Compiler, at: int, target: int) {
	if c.fn.code[at].op == .Init_Check {
		c.fn.code[at].b = i32(target)
	} else {
		c.fn.code[at].a = i32(target)
	}
}

@(private)
const_value :: proc(c: ^Compiler, v: Value) -> int {
	append(&c.prog.consts, v)
	return len(c.prog.consts) - 1
}

@(private)
emit_int :: proc(c: ^Compiler, i: i64) { emit(c, .Const_Val, const_value(c, val_int(i))) }

@(private)
emit_str :: proc(c: ^Compiler, s: string) {
	idx, ok := c.prog.str_consts[s]
	if !ok {
		idx = const_value(c, make_const_string(s))
		c.prog.str_consts[s] = idx
	}
	emit(c, .Const, idx)
}

// --- types ------------------------------------------------------------------------

@(private)
// A result (T!) is only accepted where a function's return type is written.
resolve_type :: proc(c: ^Compiler, te: ^Type_Expr, returned := false) -> ^Type {
	if te == nil do return c.prog.t_void
	t := resolve_plain_type(c, te)
	if !te.result do return t
	if !returned {
		c_error(c, te.line, "only a function can return '%s!'; handle the error where the function is called, and use '%s' here", type_name(t), type_name(t))
		return c.prog.t_void
	}
	if t == c.prog.t_error {
		c_error(c, te.line, "'Error!' would be an error either way; return 'Error' or another type")
		return c.prog.t_void
	}
	return result_of(c.prog, t)
}

@(private)
is_map_key_type :: proc(t: ^Type) -> bool {
	#partial switch t.kind {
	case .Int, .Float, .Enum, .Bool, .String, .Binary, .Rune: return true
	case .Struct:
		if !t.is_value do return false
		for f in t.fields {
			if !is_map_key_type(f.type) do return false
		}
		return true
	case .Fixed_Array:
		return is_map_key_type(t.elem)
	}
	return false
}

@(private)
resolve_plain_type :: proc(c: ^Compiler, te: ^Type_Expr) -> ^Type {
	if te.member != "" do return resolve_method_type(c, te, nil)
	if te.is_fn {
		params := make([]^Type, len(te.params), context.temp_allocator)
		for p, i in te.params {
			params[i] = resolve_type(c, p)
			if params[i].kind == .Void do c_error(c, p.line, "function parameters cannot be void")
		}
		if te.has_this do check_this_type(c, params[0], te.line)
		ret := c.prog.t_void
		if te.ret != nil do ret = resolve_type(c, te.ret, true)
		t := func_type_of(c.prog, params, ret, te.has_this)
		for d in te.dims {
			t = slice_of(c.prog, t) if d < 0 else fixed_array_of(c.prog, t, d)
		}
		return t
	}
	if te.key != nil {
		k := resolve_type(c, te.key)
		v := resolve_type(c, te.val)
		if !is_map_key_type(k) {
			c_error(c, te.line, "map keys must be int, float, enum, rune, bool, string, or a comparable value struct, not '%s'", type_name(k))
			return c.prog.t_void
		}
		if v.kind == .Void {
			c_error(c, te.line, "map values cannot be void")
			return c.prog.t_void
		}
		return map_of(c.prog, k, v)
	}
	t: ^Type
	if sub, is_tp := c.type_env[te.name]; is_tp {
		if len(te.type_args) > 0 {
			c_error(c, te.line, "type parameter '%s' cannot take type arguments", te.name)
			return c.prog.t_void
		}
		t = sub
	} else if sd, is_gen_s := c.generic_structs[te.name]; is_gen_s {
		if len(te.type_args) == 0 {
			c_error(c, te.line, "generic type '%s' requires %d type argument(s), e.g. %s<...>", te.name, len(sd.type_params), te.name)
			return c.prog.t_void
		}
		args := make([]^Type, len(te.type_args), context.temp_allocator)
		for ta, i in te.type_args do args[i] = resolve_type(c, ta)
		if c.failed do return c.prog.t_void
		t = instantiate_struct(c, sd, args, te.line)
	} else if id, is_gen_i := c.generic_ifaces[te.name]; is_gen_i {
		if len(te.type_args) == 0 {
			c_error(c, te.line, "generic interface '%s' requires %d type argument(s), e.g. %s<...>", te.name, len(id.type_params), te.name)
			return c.prog.t_void
		}
		args := make([]^Type, len(te.type_args), context.temp_allocator)
		for ta, i in te.type_args do args[i] = resolve_type(c, ta)
		if c.failed do return c.prog.t_void
		t = instantiate_iface(c, id, args, te.line)
	} else if td, is_gen_sig := c.generic_sigs[te.name]; is_gen_sig {
		t = resolve_generic_sig(c, td, te)
		if c.failed do return c.prog.t_void
	} else {
		ok: bool
		t, ok = c.prog.type_by_name[te.name]
		if !ok {
			if td, is_alias := c.aliases[te.name]; is_alias {
				t = resolve_alias(c, td)
				if c.failed do return c.prog.t_void
				ok = true
			}
		}
		if !ok || t.kind == .Null {
			c_error(c, te.line, "unknown type '%s'", te.name)
			return c.prog.t_void
		}
		if len(te.type_args) > 0 {
			if t.kind != .Struct || len(te.type_args) != 1 {
				c_error(c, te.line, "'%s' is not a generic type", type_name(t))
				return c.prog.t_void
			}
			row := resolve_type(c, te.type_args[0])
			if row.kind == .Void || row.kind == .Null {
				c_error(c, te.line, "table row type cannot be '%s'", type_name(row))
				return c.prog.t_void
			}
			t = table_of(c.prog, t, row)
		}
	}
	if len(te.dims) > 0 && t.kind == .Void {
		c_error(c, te.line, "cannot make a slice or array of void")
		return c.prog.t_void
	}
	for d in te.dims {
		t = slice_of(c.prog, t) if d < 0 else fixed_array_of(c.prog, t, d)
	}
	return t
}

// The type that an alias or a signature stands for.
@(private)
resolve_alias :: proc(c: ^Compiler, td: ^Typedef_Decl) -> ^Type {
	if td.state == .Done do return c.prog.type_by_name[td.name]
	saved_env, saved_mod, saved_file := c.type_env, c.mod, c.file
	c.type_env = nil
	c.mod = td.module
	c.file = td.file
	defer {
		c.type_env = saved_env
		c.mod = saved_mod
		c.file = saved_file
	}
	if td.state == .Busy {
		c_error(c, td.line, "type '%s' is made from itself", td.name)
		return c.prog.t_void
	}
	td.state = .Busy
	t := resolve_type(c, td.texpr)
	td.state = .Done
	c.prog.type_by_name[td.name] = t
	return t
}

// Compare<int>, for `signature bool Compare<T>(T a, T b);`
@(private)
resolve_generic_sig :: proc(c: ^Compiler, td: ^Typedef_Decl, te: ^Type_Expr) -> ^Type {
	if len(te.type_args) != len(td.type_params) {
		c_error(c, te.line, "signature '%s' needs %d type argument(s), got %d", td.name, len(td.type_params), len(te.type_args))
		return c.prog.t_void
	}
	env := make(map[string]^Type, len(te.type_args), context.temp_allocator)
	for ta, i in te.type_args do env[td.type_params[i]] = resolve_type(c, ta)
	if c.failed do return c.prog.t_void
	if td.state == .Busy {
		c_error(c, td.line, "type '%s' is made from itself", td.name)
		return c.prog.t_void
	}
	td.state = .Busy
	saved_env, saved_mod, saved_file := c.type_env, c.mod, c.file
	c.type_env = env
	c.mod = td.module
	c.file = td.file
	t := resolve_type(c, td.texpr)
	c.type_env = saved_env
	c.mod = saved_mod
	c.file = saved_file
	td.state = .New
	return t
}

// The type of a field of `owner`: with `Entity.update update;`, `this` is the owner.
@(private)
resolve_field_type :: proc(c: ^Compiler, te: ^Type_Expr, owner: ^Type) -> ^Type {
	if te.member != "" && !te.result do return resolve_method_type(c, te, owner)
	return resolve_type(c, te)
}

// Entity.update: a function with the shape of that method. `this` is the interface,
// or `owner` if there is one.
@(private)
resolve_method_type :: proc(c: ^Compiler, te: ^Type_Expr, owner: ^Type) -> ^Type {
	base := te^
	base.member = ""
	t := resolve_plain_type(c, &base)
	if c.failed do return c.prog.t_void
	if t.kind != .Interface {
		c_error(c, te.line, "'%s.%s' is no type: '%s' would have to be an interface with that method", type_name(t), te.member, type_name(t))
		return c.prog.t_void
	}
	params, ret, ok := iface_method_sig(c, t, te.member, te.line)
	if !ok do return c.prog.t_void
	all := make([]^Type, len(params) + 1, context.temp_allocator)
	all[0] = owner if owner != nil else t
	copy(all[1:], params)
	return func_type_of(c.prog, all, ret, true)
}

// What a method of an interface takes and returns. Interfaces get their methods
// after the classes got their fields, so this may have to look at the declaration.
@(private)
iface_method_sig :: proc(c: ^Compiler, t: ^Type, name: string, line: int) -> (params: []^Type, ret: ^Type, ok: bool) {
	if m := find_method(t, name); m != nil do return m.params, m.ret, true
	id := t.origin_iface if t.origin_iface != nil else c.iface_decls[t]
	if id != nil {
		for fd in id.methods {
			if fd.name != name do continue
			for busy in c.method_types {
				if busy != fd do continue
				c_error(c, line, "the type of '%s.%s' is made from itself", type_name(t), name)
				return
			}
			append(&c.method_types, fd)
			saved_env, saved_mod, saved_file := c.type_env, c.mod, c.file
			c.type_env = t.type_env
			c.mod = id.module
			c.file = id.file
			params = make([]^Type, len(fd.params))
			for p, i in fd.params do params[i] = resolve_type(c, p.texpr)
			ret = resolve_type(c, fd.ret, true)
			c.type_env = saved_env
			c.mod = saved_mod
			c.file = saved_file
			pop(&c.method_types)
			return params, ret, !c.failed
		}
	}
	c_error(c, line, "interface '%s' has no method '%s'", type_name(t), name)
	return
}

@(private)
check_this_type :: proc(c: ^Compiler, t: ^Type, line: int) {
	if t.kind == .Struct || t.kind == .Interface do return
	c_error(c, line, "'this' can be a class, a struct or an interface, not '%s'", type_name(t))
}

MAX_GENERIC_DEPTH :: 16

@(private)
type_nesting_depth :: proc(t: ^Type) -> int {
	if t == nil do return 0
	best := 0
	for a in t.origin_args {
		d := type_nesting_depth(a) + 1
		if d > best do best = d
	}
	#partial switch t.kind {
	case .Slice, .Fixed_Array, .Result:
		d := type_nesting_depth(t.elem) + 1
		if d > best do best = d
	case .Map:
		dk := type_nesting_depth(t.key) + 1
		dv := type_nesting_depth(t.elem) + 1
		if dk > best do best = dk
		if dv > best do best = dv
	case .Table:
		d := type_nesting_depth(t.elem) + 1
		if d > best do best = d
	case .Func:
		for p in t.params {
			d := type_nesting_depth(p) + 1
			if d > best do best = d
		}
		d := type_nesting_depth(t.ret) + 1
		if d > best do best = d
	}
	return best
}

@(private)
mangle_generic_name :: proc(base: string, args: []^Type) -> string {
	b := strings.builder_make()
	strings.write_string(&b, base)
	strings.write_byte(&b, '<')
	for a, i in args {
		if i > 0 do strings.write_string(&b, ", ")
		strings.write_string(&b, type_name(a))
	}
	strings.write_byte(&b, '>')
	return strings.to_string(b)
}

@(private)
instantiate_struct :: proc(c: ^Compiler, sd: ^Struct_Decl, args: []^Type, line: int) -> ^Type {
	if len(args) != len(sd.type_params) {
		c_error(c, line, "generic type '%s' expects %d type argument(s), got %d", sd.name, len(sd.type_params), len(args))
		return c.prog.t_void
	}
	for a in args {
		if a.kind == .Void || a.kind == .Null {
			c_error(c, line, "cannot instantiate '%s' with '%s'", sd.name, type_name(a))
			return c.prog.t_void
		}
		if type_nesting_depth(a) >= MAX_GENERIC_DEPTH {
			c_error(c, line, "generic type nesting depth exceeded while instantiating '%s' (infinite recursive generic?)", sd.name)
			return c.prog.t_void
		}
	}
	mangled := mangle_generic_name(sd.name, args)
	if existing, ok := c.prog.type_by_name[mangled]; ok do return existing

	t := program_add_type(c.prog, .Struct, mangled)
	t.is_value = sd.is_value
	t.file = sd.file
	t.line = sd.line
	t.origin_decl = sd
	t.origin_args = make([]^Type, len(args))
	copy(t.origin_args, args)

	env := make(map[string]^Type, len(args))
	for tp, i in sd.type_params do env[tp] = args[i]
	t.type_env = env
	append(&c.inst_structs, t)

	saved_env := c.type_env
	saved_mod := c.mod
	saved_file := c.file
	saved_line := c.line
	c.type_env = env
	c.mod = sd.module
	c.file = sd.file
	c.line = sd.line
	defer {
		c.type_env = saved_env
		c.mod = saved_mod
		c.file = saved_file
		c.line = saved_line
	}

	for f in sd.fields {
		ft := resolve_field_type(c, f.texpr, t)
		if c.failed do return t
		if ft.kind == .Void do c_error(c, f.line, "field '%s' cannot be void", f.name)
		if field_index(t, f.name) >= 0 do c_error(c, f.line, "duplicate field '%s'", f.name)
		append(&t.fields, Field{name = f.name, type = ft, tags = f.tags[:]})
	}
	if c.failed do return t

	if c.layouts_done {
		if t.is_value {
			visit_state := make(map[^Type]u8, len(c.prog.types), context.temp_allocator)
			check_val_cycle(c, t, &visit_state, sd.line)
			if c.failed do return t
		}
		laid_out := make(map[^Type]bool, len(c.prog.types), context.temp_allocator)
		compute_type_layout(t, &laid_out)
	}

	for fd in sd.methods {
		if field_index(t, fd.name) >= 0 || find_method(t, fd.name) != nil || find_generic_method(t, fd.name) != nil {
			c_error(c, fd.line, "'%s' is already a member of '%s'", fd.name, mangled)
			continue
		}
		if len(fd.type_params) > 0 {
			append(&t.generic_methods, fd)
			continue
		}
		f := make_func(c, fd, fmt.aprintf("%s.%s", mangled, fd.name))
		f.owner = t
		f.is_inst = true
		append(&t.methods, Method{name = fd.name, func = f, params = f.params[:], defaults = f.defaults[:], ret = f.ret})
		append(&c.pending_bodies, Pending_Func{fn = f, type_env = env})
	}
	return t
}

@(private)
instantiate_iface :: proc(c: ^Compiler, id: ^Iface_Decl, args: []^Type, line: int) -> ^Type {
	if len(args) != len(id.type_params) {
		c_error(c, line, "generic interface '%s' expects %d type argument(s), got %d", id.name, len(id.type_params), len(args))
		return c.prog.t_void
	}
	for a in args {
		if a.kind == .Void || a.kind == .Null {
			c_error(c, line, "cannot instantiate '%s' with '%s'", id.name, type_name(a))
			return c.prog.t_void
		}
		if type_nesting_depth(a) >= MAX_GENERIC_DEPTH {
			c_error(c, line, "generic type nesting depth exceeded while instantiating '%s'", id.name)
			return c.prog.t_void
		}
	}
	mangled := mangle_generic_name(id.name, args)
	if existing, ok := c.prog.type_by_name[mangled]; ok do return existing

	t := program_add_type(c.prog, .Interface, mangled)
	t.file = id.file
	t.line = id.line
	t.origin_iface = id
	t.origin_args = make([]^Type, len(args))
	copy(t.origin_args, args)

	env := make(map[string]^Type, len(args))
	for tp, i in id.type_params do env[tp] = args[i]
	t.type_env = env

	saved_env := c.type_env
	saved_mod := c.mod
	saved_file := c.file
	saved_line := c.line
	c.type_env = env
	c.mod = id.module
	c.file = id.file
	c.line = id.line
	defer {
		c.type_env = saved_env
		c.mod = saved_mod
		c.file = saved_file
		c.line = saved_line
	}

	for f in id.fields {
		append(&t.fields, Field{name = f.name, type = resolve_type(c, f.texpr)})
	}
	for fd in id.methods {
		append(&t.methods, iface_method(c, id, fd))
	}
	return t
}

// A method that an interface asks for. The default values are those of the interface:
// a call through it doesn't know which class it will find.
@(private)
iface_method :: proc(c: ^Compiler, id: ^Iface_Decl, fd: ^Func_Decl) -> Method {
	params := make([]^Type, len(fd.params))
	defaults := make([]^Node, len(fd.params))
	for p, i in fd.params {
		params[i] = resolve_type(c, p.texpr)
		defaults[i] = p.def_val
		if p.def_val == nil && i > 0 && defaults[i - 1] != nil {
			c_error(c, p.line, "parameter '%s' needs a default value because a previous parameter has one", p.name)
		}
	}
	return Method{name = fd.name, params = params, defaults = defaults, module = id.module, ret = resolve_type(c, fd.ret, true)}
}

@(private)
instantiate_func :: proc(c: ^Compiler, fd: ^Func_Decl, args: []^Type, owner: ^Type, base_env: map[string]^Type, line: int) -> ^Func {
	if len(args) != len(fd.type_params) {
		c_error(c, line, "generic function '%s' expects %d type argument(s), got %d", fd.name, len(fd.type_params), len(args))
		return nil
	}
	for a in args {
		if a.kind == .Void || a.kind == .Null {
			c_error(c, line, "cannot instantiate '%s' with '%s'", fd.name, type_name(a))
			return nil
		}
		if type_nesting_depth(a) >= MAX_GENERIC_DEPTH {
			c_error(c, line, "generic nesting depth exceeded while instantiating '%s' (infinite generic recursion?)", fd.name)
			return nil
		}
	}
	base_name := fmt.aprintf("%s.%s", owner.name, fd.name) if owner != nil else fd.name
	mangled := mangle_generic_name(base_name, args)
	if existing, ok := c.prog.func_by_name[mangled]; ok do return existing

	env := make(map[string]^Type, len(base_env) + len(args))
	for k, v in base_env do env[k] = v
	for tp, i in fd.type_params do env[tp] = args[i]

	saved_env := c.type_env
	saved_mod := c.mod
	saved_file := c.file
	saved_line := c.line
	c.type_env = env
	c.mod = fd.module
	c.file = fd.file
	c.line = fd.line
	defer {
		c.type_env = saved_env
		c.mod = saved_mod
		c.file = saved_file
		c.line = saved_line
	}

	f := make_func(c, fd, mangled)
	f.owner = owner
	f.is_inst = true
	c.prog.func_by_name[mangled] = f
	append(&c.pending_bodies, Pending_Func{fn = f, type_env = env})
	return f
}

@(private)
find_generic_method :: proc(t: ^Type, name: string) -> ^Func_Decl {
	for fd in t.generic_methods {
		if fd.name == name do return fd
	}
	return nil
}

@(private)
find_generic_func :: proc(c: ^Compiler, name: string) -> (^Func_Decl, bool) {
	if full, qualified := own_name(c, name); qualified {
		if fd, ok := c.generic_funcs[full]; ok do return fd, true
		if !c.prog.prelude_names[name] do return nil, false
	}
	fd, ok := c.generic_funcs[name]
	return fd, ok
}

field_index :: proc(t: ^Type, name: string) -> int {
	for f, i in t.fields {
		if f.name == name do return i
	}
	return -1
}

find_method :: proc(t: ^Type, name: string) -> ^Method {
	for &m in t.methods {
		if m.name == name do return &m
	}
	return nil
}

@(private)
make_func :: proc(c: ^Compiler, fd: ^Func_Decl, name: string) -> ^Func {
	f := new(Func)
	f.name = name
	f.decl = fd
	f.file = fd.file
	f.ret = resolve_type(c, fd.ret, true)
	seen_default := false
	for p in fd.params {
		pt := resolve_type(c, p.texpr)
		if pt.kind == .Void do c_error(c, p.line, "parameter '%s' cannot be void", p.name)
		if p.name == "this" {
			check_this_type(c, pt, p.line)
			f.has_this = true
		}
		if p.def_val != nil {
			seen_default = true
		} else if seen_default {
			c_error(c, p.line, "parameter '%s' needs a default value because a previous parameter has one", p.name)
		}
		append(&f.params, pt)
		append(&f.defaults, p.def_val)
	}
	f.index = len(c.prog.funcs)
	append(&c.prog.funcs, f)
	return f
}

// The value on the stack goes into an interface: what the value itself doesn't say of its type.
@(private)
emit_boxed :: proc(c: ^Compiler, have: ^Type) {
	#partial switch have.kind {
	case .Slice:       emit(c, .Own_Slice, have.index)
	case .Enum, .Rune: emit(c, .Box, have.index)
	}
}

@(private)
coerce :: proc(c: ^Compiler, have, want: ^Type, line: int) -> bool {
	if have == want do return true
	if want.kind == .Result {
		// returning: an Error is the failure, anything else has to be the T
		if have == c.prog.t_error {
			emit(c, .To_Err)
			return true
		}
		if have.kind == .Result { // LocalFile! as File!: the same value
			if want.elem.kind == .Interface && have.elem.kind != .Slice && satisfies(have.elem, want.elem) do return true
			if want.elem.kind == .Table && have.elem == want.elem.key do return true
			if have.elem.kind == .Table && want.elem == have.elem.key do return true
			c_error(c, line, "cannot use '%s' as '%s'; `try` gives the '%s' and passes the error on", type_name(have), type_name(want), type_name(have.elem))
			return false
		}
		if have.kind == .Void && want.elem.kind == .Void { // return try f(); it worked, and nothing is on the stack
			emit(c, .Push_Nil)
			return true
		}
		return coerce(c, have, want.elem, line)
	}
	if have.kind == .Result {
		unhandled(c, have, line)
		return false
	}
	if want.kind == .Table && have == want.key do return true
	if have.kind == .Table && want == have.key do return true
	if want.kind == .Float && have.kind == .Int {
		emit(c, .I2F, 0)
		return true
	}
	if have.kind == .Null && is_ref_type(want) {
		hint_type(c, want)
		return true
	}
	if func_fits(have, want) {
		hint_type(c, want)
		emit(c, .Nop) // so that the hint doesn't end up behind a jump to the next instruction
		return true
	}
	if want.kind == .Interface && satisfies(have, want) {
		emit_boxed(c, have)
		hint_type(c, want)
		return true // an interface value is just the underlying reference
	}
	if want.kind == .Interface && have.kind == .Interface {
		c_error(c, line, "'%s' does not statically satisfy '%s'; use a checked cast: %s(x)",
			type_name(have), type_name(want), type_name(want))
		return false
	}
	if want.kind == .Interface {
		c_error(c, line, "'%s' does not satisfy interface '%s'%s", type_name(have), type_name(want), missing_member(have, want))
		return false
	}
	if have.kind == .Null {
		c_error(c, line, "'%s' cannot be null", type_name(want))
		return false
	}
	c_error(c, line, "cannot use '%s' as '%s'", type_name(have), type_name(want))
	return false
}

// Where a T and a T! meet, as in `return ok ? value : fail()`: to the VM they are
// the same value, tools/loki-tp has to know that the T is to become a T!.
@(private)
hint_result :: proc(c: ^Compiler, have, want: ^Type) {
	if want.kind != .Result || have.kind == .Result || have == c.prog.t_error do return
	if hints := c.fn.type_hints[:]; len(hints) > 0 && hints[len(hints) - 1].pc == here(c) do emit(c, .Nop) // coerce left one here
	hint_type(c, want)
	emit(c, .Nop)
}

// A T! was used as if it were a T.
@(private)
unhandled :: proc(c: ^Compiler, t: ^Type, line: int) {
	if t.elem.kind == .Void {
		c_error(c, line, "this may be an error ('void!'): pass it on with `try`, or handle it with `catch (e) {{ ... }}`")
		return
	}
	c_error(c, line, "this may be an error ('%s'): write (try ...) to pass it on, or (... catch value) to handle it", type_name(t))
}

@(private)
missing_member :: proc(have, iface: ^Type) -> string {
	for f in iface.fields {
		if have.kind == .Struct {
			i := field_index(have, f.name)
			if i < 0 || !type_sig_equal(have.fields[i].type, f.type) {
				return fmt.tprintf(" (missing field '%s %s')", type_name(f.type), f.name)
			}
		} else if !((have.kind == .String || have.kind == .Binary || have.kind == .Slice) && f.name == "len") {
			return fmt.tprintf(" (missing field '%s %s')", type_name(f.type), f.name)
		}
	}
	for m in iface.methods {
		if have.kind != .Struct do return fmt.tprintf(" (missing method '%s')", m.name)
		hm := find_method(have, m.name)
		if hm == nil {
			fi := field_index(have, m.name)
			if fi < 0 do return fmt.tprintf(" (missing method '%s')", m.name)
			if fn_field_mode(have, have.fields[fi].type, m.params, m.ret) != .No do continue
			return fmt.tprintf(" (its field '%s' is a '%s', and should be a '%s.%s')", m.name, type_name(have.fields[fi].type), type_name(iface), m.name)
		}
		if !method_sig_equal(hm^, m) {
			b := strings.builder_make(context.temp_allocator)
			write_param_types(&b, m.params)
			return fmt.tprintf(" (its method should be '%s %s%s')", type_name(m.ret), m.name, strings.to_string(b))
		}
	}
	return ""
}

// --- scopes ------------------------------------------------------------------------

@(private)
begin_func :: proc(c: ^Compiler, f: ^Func) {
	c.fn = f
	clear(&c.scopes)
	clear(&c.slot_prim)
	clear(&c.slot_types)
	c.gen = nil
	c.deep_handlers = 0
	clear(&c.slice_muts)
	c.escape_depth = 0
	clear(&c.loops)
	c.next_slot = 0
	c.this_type = nil
	c.this_slot = -1
	c.is_lambda = false
	c.handlers = 0
	clear(&c.captures)
	append(&c.scopes, Scope{start_slot = 0})
}

@(private)
end_func :: proc(c: ^Compiler) {
	// Returning releases every slot, so the outermost scope needs no clearing.
	pop(&c.scopes)
}

@(private)
push_scope :: proc(c: ^Compiler) {
	append(&c.scopes, Scope{start_slot = c.next_slot})
}

@(private)
emit_defers_from :: proc(c: ^Compiler, target_depth: int) {
	if len(c.scopes) <= target_depth do return
	c.in_defer += 1
	defer c.in_defer -= 1
	for si := len(c.scopes) - 1; si >= target_depth; si -= 1 {
		ds := c.scopes[si].defers
		for di := len(ds) - 1; di >= 0; di -= 1 {
			stmt(c, ds[di])
		}
	}
}

@(private)
has_any_defers :: proc(c: ^Compiler) -> bool {
	for s in c.scopes {
		if len(s.defers) > 0 do return true
	}
	return false
}

// Leaving a block releases the references its locals hold, so objects die at
// the end of the scope that owned them rather than at function return.
@(private)
pop_scope :: proc(c: ^Compiler) {
	top := len(c.scopes) - 1
	if len(c.scopes[top].defers) > 0 {
		emit_defers_from(c, top)
	}
	s := pop(&c.scopes)
	for slot in s.start_slot ..< c.next_slot {
		if slot >= len(c.slot_prim) || !c.slot_prim[slot] {
			emit(c, .Clear_Local, slot)
		}
	}
	c.next_slot = s.start_slot
}

@(private)
alloc_slot :: proc(c: ^Compiler, is_prim := false, t: ^Type = nil) -> int {
	s := c.next_slot
	c.next_slot += 1
	if c.next_slot > c.fn.n_locals do c.fn.n_locals = c.next_slot
	if s < len(c.slot_prim) {
		c.slot_prim[s] = is_prim
		c.slot_types[s] = t
	} else {
		append(&c.slot_prim, is_prim)
		append(&c.slot_types, t)
	}
	if !is_prim do c.fn.has_ref_locals = true
	return s
}

@(private)
declare_local :: proc(c: ^Compiler, name: string, t: ^Type, line: int, is_const := false, is_param := false) -> int {
	scope := &c.scopes[len(c.scopes) - 1]
	if _, exists := scope.names[name]; exists {
		c_error(c, line, "'%s' is already declared in this scope", name)
	}
	slot := alloc_slot(c, is_prim_val(t), t)
	scope.names[name] = Local{slot = slot, type = t, is_const = is_const, is_param = is_param}
	return slot
}

@(private)
lookup :: proc(c: ^Compiler, name: string) -> (Local, bool) {
	for i := len(c.scopes) - 1; i >= 0; i -= 1 {
		if l, ok := c.scopes[i].names[name]; ok do return l, true
	}
	return {}, false
}

// --- functions ---------------------------------------------------------------------

@(private)
compile_func_body :: proc(c: ^Compiler, f: ^Func) {
	if c.failed do return
	c.file = f.file
	c.mod = f.decl.module
	begin_func(c, f)
	if f.decl.yields do gen_begin(c, f)
	if f.owner != nil {
		c.this_type = f.owner
		c.this_slot = alloc_slot(c, false, f.owner) // receiver is passed first
	}
	declare_params(c, f)
	gen_params_done(c)
	c.line = f.decl.line
	for s in f.decl.body.list do stmt(c, s)
	if has_any_defers(c) do emit_defers_from(c, 0)
	emit_end(c, f)
	check_slice_param_warnings(c)
	gen_end(c)
	end_func(c)
}

@(private)
declare_params :: proc(c: ^Compiler, f: ^Func) {
	for p, i in f.decl.params {
		if p.name == "this" {
			c.this_type = f.params[i]
			c.this_slot = alloc_slot(c, is_prim_val(f.params[i]), f.params[i])
			continue
		}
		declare_local(c, p.name, f.params[i], p.line, is_param = true)
	}
}

// What happens when the last statement of f has run.
@(private)
emit_end :: proc(c: ^Compiler, f: ^Func) {
	switch {
	case c.gen != nil:
		gen_leave(c)
	case f.ret.kind == .Void:
		emit(c, .Ret_Void)
	case f.ret.kind == .Result && f.ret.elem.kind == .Void: // it worked
		emit(c, .Push_Nil)
		emit(c, .Ret)
	case:
		emit(c, .Missing_Ret)
	}
}

// Global variables: initialised once by __init. On hot reload, globals that
// were carried over from the previous program skip their initialiser.
@(private)
compile_global :: proc(c: ^Compiler, n: ^Node) {
	if c.failed do return
	c.line = n.line
	c.mod = n.module
	if n.module != nil do c.file = n.module.path
	if _, exists := c.prog.global_by_name[n.name]; exists {
		c_error(c, n.line, "global '%s' is already declared", n.name)
		return
	}
	t: ^Type
	if n.texpr != nil {
		t = resolve_type(c, n.texpr)
		if t.kind == .Void do c_error(c, n.line, "variable '%s' cannot be void", n.name)
	}
	g := len(c.prog.globals)
	append(&c.prog.globals, Global_Info{name = n.name, type = t, is_const = n.bval, file = c.file, line = n.line})

	check := emit(c, .Init_Check, g, 0)
	if n.a != nil {
		if t != nil {
			expr_to(c, n.a, t)
		} else {
			t = expr(c, n.a, nil)
			if t.kind == .Void || t.kind == .Null do c_error(c, n.line, "cannot infer the type of '%s'", n.name)
			c.prog.globals[g].type = t
		}
	} else {
		emit(c, .Zero, t.index)
	}
	emit(c, .Store_Global, g)
	patch(c, check, here(c))
	// Registered after the initialiser, so it can't refer to itself.
	c.prog.global_by_name[n.name] = g
	if n.module != nil && n.module.is_prelude do c.prog.prelude_names[n.name] = true
}

// --- modules: name resolution ----------------------------------------------------------
//
// Names declared in an imported module are stored as "key.name". Code in a
// module sees its own names unprefixed, plus prelude names; the main
// script's names have no prefix at all.

@(private)
own_name :: proc(c: ^Compiler, name: string) -> (string, bool) {
	if c.mod == nil || c.mod.key == "" do return name, false
	return fmt.tprintf("%s.%s", c.mod.key, name), true
}

@(private)
find_func :: proc(c: ^Compiler, name: string) -> (^Func, bool) {
	if full, qualified := own_name(c, name); qualified {
		if f, ok := c.prog.func_by_name[full]; ok do return f, true
		if !c.prog.prelude_names[name] do return nil, false
	}
	v, ok := c.prog.func_by_name[name]
	return v, ok
}

@(private)
find_global :: proc(c: ^Compiler, name: string) -> (int, bool) {
	if full, qualified := own_name(c, name); qualified {
		if g, ok := c.prog.global_by_name[full]; ok do return g, true
		if !c.prog.prelude_names[name] do return 0, false
	}
	v, ok := c.prog.global_by_name[name]
	return v, ok
}

@(private)
find_type :: proc(c: ^Compiler, name: string) -> (^Type, bool) {
	if t, ok := c.type_env[name]; ok do return t, true
	if full, qualified := own_name(c, name); qualified {
		if t, ok := c.prog.type_by_name[full]; ok do return t, true
		if !c.prog.prelude_names[name] && !is_builtin_type_name(name) do return nil, false
	}
	v, ok := c.prog.type_by_name[name]
	return v, ok
}

@(private)
is_builtin_type_name :: proc(name: string) -> bool {
	switch name {
	case "int", "float", "bool", "string", "binary", "rune", "void", "MessageQueue", "Any", "Type",
	     "i8", "i16", "i32", "i64", "u8", "u16", "u32", "u64", "f32", "f64": return true
	}
	return false
}

// The module an identifier names (`enemies` in `enemies.spawn_wave()`),
// unless a local, field, or global variable of that name hides it.
// (Functions have no `.member` fields/methods, so a bare function like SDL's
// `time()` never hides an imported module alias in `time.now()`.)
@(private)
module_key :: proc(c: ^Compiler, n: ^Node) -> (string, bool) {
	if n.kind != .Ident || c.mod == nil do return "", false
	key, ok := c.mod.aliases[n.name]
	if !ok do return "", false
	if _, local := lookup(c, n.name); local do return "", false
	if c.is_lambda {
		if i, _ := capture_at(c, len(c.outer), n.name); i >= 0 do return "", false
	}
	if c.this_type != nil && field_index(c.this_type, n.name) >= 0 do return "", false
	if _, g := find_global(c, n.name); g do return "", false
	return key, true
}

// The type a node names: `Player`, or `entities.Player`, unless shadowed.
@(private)
type_named :: proc(c: ^Compiler, n: ^Node) -> ^Type {
	if n.kind == .Type_Ref do return resolve_type(c, n.texpr)
	if n.kind == .Member {
		key, ok := module_key(c, n.a)
		if !ok do return nil
		t, found := c.prog.type_by_name[fmt.tprintf("%s.%s", key, n.name)]
		return t if found else nil
	}
	if n.kind != .Ident do return nil
	if _, ok := lookup(c, n.name); ok do return nil
	if c.this_type != nil && field_index(c.this_type, n.name) >= 0 do return nil
	if _, ok := find_global(c, n.name); ok do return nil
	t, ok := find_type(c, n.name)
	return t if ok else nil
}

// --- statements ---------------------------------------------------------------------

@(private)
stmt :: proc(c: ^Compiler, n: ^Node) {
	if c.failed do return
	c.line = n.line
	#partial switch n.kind {
	case .Block:
		push_scope(c)
		for s in n.list do stmt(c, s)
		pop_scope(c)

	case .Var_Decl:
		t: ^Type
		if n.texpr != nil {
			t = resolve_type(c, n.texpr)
			if t.kind == .Void do c_error(c, n.line, "variable '%s' cannot be void", n.name)
		}
		if n.a != nil {
			c.whole = n.a
			if t != nil {
				expr_to(c, n.a, t)
			} else {
				t = expr(c, n.a, nil)
				if t.kind == .Void || t.kind == .Null {
					c_error(c, n.line, "cannot infer the type of '%s'", n.name)
				}
			}
		} else {
			emit(c, .Zero, t.index)
		}
		slot := declare_local(c, n.name, t, n.line, n.bval)
		emit(c, Op.Store_Local_Val if is_prim_val(t) else Op.Store_Local, slot)

	case .Expr_Stmt:
		if n.a.kind == .Else {
			c.whole = n.a
			compile_else(c, n.a, nil, false)
			return
		}
		t := expr_raw(c, n.a, nil)
		if t.kind == .Result {
			c_error(c, n.line, "this may fail (it gives '%s'), and the error would go unnoticed: pass it on with `try`, or handle it with `catch (e) {{ ... }}`", type_name(t))
			return
		}
		if t.kind != .Void do emit(c, .Pop)

	case .Assign:
		lv, ok := lv_prepare(c, n.a)
		if !ok do return
		if n.op == .Eq {
			if lv.kind == .Local do c.whole = n.b
			if lv.kind != .Local do c.escape_depth += 1
			expr_to(c, n.b, lv.type)
			if lv.kind != .Local do c.escape_depth -= 1
		} else {
			op := compound_op(c, n.op, lv.type, n.line)
			lv_load(c, lv)
			expr_to(c, n.b, lv.type)
			emit(c, op)
			if is_narrow_scalar(lv.type.scalar) do emit(c, .Narrow, int(lv.type.scalar))
		}
		lv_store(c, lv)

	case .Inc_Dec:
		lv, ok := lv_prepare(c, n.a)
		if !ok do return
		up := n.op == .PlusPlus
		if lv.kind == .Local && (lv.type == c.prog.t_int || lv.type.kind == .Rune) {
			emit(c, .Inc_Local_I, lv.slot, 1 if up else -1)
			return
		}
		lv_load(c, lv)
		#partial switch lv.type.kind {
		case .Int, .Rune:
			if is_unsigned_scalar(lv.type.scalar) {
				emit(c, .Const_Val, const_value(c, val_uint(1)))
			} else {
				emit_int(c, 1)
			}
			emit(c, Op.Add_I if up else Op.Sub_I)
			if is_narrow_scalar(lv.type.scalar) do emit(c, .Narrow, int(lv.type.scalar))
		case .Float:
			emit(c, .Const_Val, const_value(c, val_float(1)))
			emit(c, Op.Add_F if up else Op.Sub_F)
			if lv.type.scalar == .F32 do emit(c, .Narrow, int(Scalar_Kind.F32))
		case:
			c_error(c, n.line, "'++'/'--' needs an int or float, got '%s'", type_name(lv.type))
			return
		}
		lv_store(c, lv)

	case .If:
		// Smart `is` binding: `if (e is Orc orc) { ... }`
		if n.a.kind == .Is && n.a.name != "" {
			push_scope(c)
			ft := expr(c, n.a.a, nil)
			target_t := resolve_type(c, n.a.texpr)
			if ft.kind != .Interface {
				c_error(c, n.a.line, "'is' needs an interface value, got '%s'", type_name(ft))
			}
			tmp := alloc_slot(c, false, ft)
			emit(c, .Store_Local, tmp)
			emit(c, .Load_Local, tmp)
			emit(c, .Is, target_t.index)
			jf := emit(c, .Jmp_False)
			push_scope(c)
			bslot := declare_local(c, n.a.name, target_t, n.a.line)
			emit(c, .Load_Local, tmp)
			emit(c, .Cast, target_t.index)
			emit(c, .Store_Local, bslot)
			stmt(c, n.b)
			pop_scope(c)
			if n.c != nil {
				jend := emit(c, .Jmp)
				patch(c, jf, here(c))
				stmt(c, n.c)
				patch(c, jend, here(c))
			} else {
				patch(c, jf, here(c))
			}
			pop_scope(c)
			return
		}
		expr_to(c, n.a, c.prog.t_bool)
		jf := emit(c, .Jmp_False)
		stmt(c, n.b)
		if n.c != nil {
			jend := emit(c, .Jmp)
			patch(c, jf, here(c))
			stmt(c, n.c)
			patch(c, jend, here(c))
		} else {
			patch(c, jf, here(c))
		}

	case .While:
		loop_ctx := new_loop(c)
		top := here(c)
		expr_to(c, n.a, c.prog.t_bool)
		jf := emit(c, .Jmp_False)
		append(&c.loops, loop_ctx)
		stmt(c, n.b)
		emit(c, .Jmp, top)
		end_loop(c, top, here(c))
		patch(c, jf, here(c))

	case .For:
		push_scope(c)
		if n.a != nil do stmt(c, n.a)
		loop_ctx := new_loop(c)
		top := here(c)
		jf := -1
		if n.b != nil {
			expr_to(c, n.b, c.prog.t_bool)
			jf = emit(c, .Jmp_False)
		}
		append(&c.loops, loop_ctx)
		stmt(c, n.d)
		cont := here(c)
		if n.c != nil do stmt(c, n.c)
		emit(c, .Jmp, top)
		end_loop(c, cont, here(c))
		if jf >= 0 do patch(c, jf, here(c))
		pop_scope(c)

	case .For_Each:
		compile_for_each(c, n)

	case .Match:
		compile_match(c, n)

	case .Defer:
		if c.fn == c.prog.init {
			c_error(c, n.line, "'defer' can only be used inside a function")
			return
		}
		append(&c.scopes[len(c.scopes) - 1].defers, n.a)

	case .Yield:
		compile_yield(c, n)

	case .Return:
		if c.in_defer > 0 {
			c_error(c, n.line, "'return' is not allowed inside a 'defer'")
			return
		}
		if c.fn == c.prog.init {
			c_error(c, n.line, "'return' outside of a function")
			return
		}
		if c.gen != nil {
			gen_return_stmt(c, n)
			return
		}
		if c.fn.ret == c.t_infer {
			infer_lambda_ret(c, n.a)
			if c.failed || n.a == nil {
				emit(c, .Ret_Void)
				return
			}
			emit_ret(c)
			return
		}
		if c.fn.ret.kind == .Void {
			if n.a != nil do c_error(c, n.line, "void function '%s' cannot return a value", c.fn.name)
			if has_any_defers(c) do emit_defers_from(c, 0)
			emit(c, .Ret_Void)
		} else {
			if n.a == nil && c.fn.ret.kind == .Result && c.fn.ret.elem.kind == .Void {
				if has_any_defers(c) do emit_defers_from(c, 0)
				emit(c, .Push_Nil) // it worked
				emit(c, .Ret)
				return
			}
			if n.a == nil {
				c_error(c, n.line, "function '%s' must return a '%s'", c.fn.name, type_name(c.fn.ret))
				return
			}
			c.escape_depth += 1
			expr_to(c, n.a, c.fn.ret)
			c.escape_depth -= 1
			emit_ret(c)
		}

	case .Break, .Continue:
		if c.in_defer > 0 {
			c_error(c, n.line, "'%s' is not allowed inside a 'defer'", "break" if n.kind == .Break else "continue")
			return
		}
		if len(c.loops) == 0 {
			c_error(c, n.line, "'%s' outside of a loop", "break" if n.kind == .Break else "continue")
			return
		}
		if n.kind == .Break {
			lp := c.loops[len(c.loops) - 1]
			emit_defers_from(c, lp.scope_depth)
			leave_handlers(c, lp)
			append(&c.loops[len(c.loops) - 1].breaks, emit(c, .Jmp))
		} else {
			// continue skips past enclosing matches to the nearest loop
			target := -1
			for i := len(c.loops) - 1; i >= 0; i -= 1 {
				if !c.loops[i].is_match {
					target = i
					break
				}
			}
			if target < 0 {
				c_error(c, n.line, "'continue' outside of a loop")
				return
			}
			lp := c.loops[target]
			emit_defers_from(c, lp.scope_depth)
			leave_handlers(c, lp)
			append(&c.loops[target].continues, emit(c, .Jmp))
		}

	case:
		c_error(c, n.line, "expected a statement")
	}
}

// Call before emitting a loop's first instruction (or a match's).
@(private)
new_loop :: proc(c: ^Compiler, is_match := false) -> Loop_Ctx {
	l := Loop_Ctx{is_match = is_match, handlers = c.handlers, mark = -1, scope_depth = len(c.scopes)}
	if c.handlers > 0 {
		l.mark = alloc_slot(c)
		emit(c, .Mark, l.mark)
	}
	return l
}

// Jumping out of an `catch` handler abandons the expression it belongs to.
@(private)
leave_handlers :: proc(c: ^Compiler, target: Loop_Ctx) {
	if c.handlers > target.handlers do emit(c, .Drop_To, target.mark)
}

// Does control never get past this statement? `in_match`: a break only
// leaves a match that is part of it.
@(private)
leaves :: proc(n: ^Node, in_match := false) -> bool {
	if n == nil do return false
	#partial switch n.kind {
	case .Return, .Continue: return true
	case .Break: return !in_match
	case .Block:
		for s in n.list do if leaves(s, in_match) do return true
	case .If:
		return leaves(n.b, in_match) && leaves(n.c, in_match)
	case .Match:
		has_default := false
		for cl in n.list {
			if cl.bval do has_default = true
			if has_break(cl.c) || !leaves(cl.c, true) do return false
		}
		return has_default
	}
	return false
}

// Is there a break in it that belongs to the statement around it?
@(private)
has_break :: proc(n: ^Node) -> bool {
	if n == nil do return false
	#partial switch n.kind {
	case .Break: return true
	case .Block:
		for s in n.list do if has_break(s) do return true
	case .If: return has_break(n.b) || has_break(n.c)
	}
	return false
}

// try a: the T of a T!, or returns its error from this function.
// Returns what is on the stack.
@(private)
emit_ret :: proc(c: ^Compiler) {
	if has_any_defers(c) {
		// Evaluate return expression BEFORE running deferred cleanup!
		ret_slot := alloc_slot(c)
		emit(c, .Store_Local, ret_slot)
		emit_defers_from(c, 0)
		emit(c, .Take_Local, ret_slot)
	}
	emit(c, .Ret)
}

@(private)
compile_try :: proc(c: ^Compiler, n: ^Node) -> ^Type {
	return finish_try(c, expr_raw(c, n.a, nil), n.line)
}

// The rest of it, with the T! on the stack.
@(private)
finish_try :: proc(c: ^Compiler, t: ^Type, line: int) -> ^Type {
	if c.failed do return c.prog.t_void
	if t.kind != .Result {
		if _, can_fail, ok := iter_elem(t); ok && can_fail {
			c_error(c, line, "making a '%s' can't fail, only its steps can: write `for (T x : try ...)`, or `try it.next()`", type_name(t))
			return c.prog.t_void
		}
		c_error(c, line, "`try` needs something that may be an error, like 'int!', got '%s'", type_name(t))
		return c.prog.t_void
	}
	if c.fn == c.prog.init {
		c_error(c, line, "`try` passes an error to the caller, and a global has none: use `catch`")
		return c.prog.t_void
	}
	if c.fn.ret == c.t_infer {
		c_error(c, line, "`try` needs to know what this lambda returns: write its types, as in int!(string s) => ...")
		return c.prog.t_void
	}
	if c.fn.ret.kind != .Result {
		if c.gen != nil {
			c_error(c, line, "`try` ends this generator with an error, so it has to return 'TryIter<%s>': or use `catch`", type_name(c.gen.elem))
			return c.prog.t_void
		}
		c_error(c, line, "`try` passes an error to the caller, but this function returns '%s': make that '%s!', or use `catch`", type_name(c.fn.ret), type_name(c.fn.ret))
		return c.prog.t_void
	}
	ok := emit(c, .Jmp_Ok)
	if has_any_defers(c) {
		err_slot := alloc_slot(c)
		emit(c, .Store_Local, err_slot)
		emit(c, .Drop_To, -1) // discard any unfinished expression operands before defers
		emit_defers_from(c, 0)
		emit(c, .Take_Local, err_slot)
	}
	emit(c, .Ret)
	patch(c, ok, here(c))
	if t.elem.kind == .Void do emit(c, .Pop)
	return t.elem
}

// a catch b: a's T, or b if it is an error. b may be a T! itself, and then so
// is the whole.
// a catch (e) { ... }: a's T; the block has to leave, unless no value is
// wanted (a is void!, or the expression is a statement).
@(private)
compile_else :: proc(c: ^Compiler, n: ^Node, want: ^Type, want_value: bool) -> ^Type {
	prog := c.prog
	t := expr_raw(c, n.a, want)
	if c.failed do return prog.t_void
	if t.kind != .Result {
		c_error(c, n.line, "`catch` needs something that may be an error, like 'int!', got '%s'", type_name(t))
		return prog.t_void
	}
	has_value := want_value && t.elem.kind != .Void
	if !has_value && t.elem.kind != .Void && n.b != nil {
		c_error(c, n.line, "this value is not used: handle the error with `catch (e) {{ ... }}`")
		return prog.t_void
	}
	if t.elem.kind == .Void && n.b != nil {
		c_error(c, n.line, "'void!' has no value to replace: handle the error with `catch (e) {{ ... }}`")
		return prog.t_void
	}

	ok := emit(c, .Jmp_Ok)
	result := t.elem
	if n.b != nil {
		emit(c, .Pop)
		have := expr_raw(c, n.b, t.elem)
		if c.failed do return prog.t_void
		if have.kind == .Result {
			coerce(c, have, t, n.line)
			result = t
		} else {
			coerce(c, have, t.elem, n.line)
		}
		patch(c, ok, here(c))
		return result
	}

	if has_value && !leaves(n.c) {
		c_error(c, n.line, "there is no '%s' after this block: end it with return, break or continue, or write `catch value`", type_name(t.elem))
		return prog.t_void
	}
	deep := n != c.whole
	if deep do c.deep_handlers += 1
	c.handlers += 1
	push_scope(c)
	if n.name != "" {
		emit(c, .From_Err)
		emit(c, .Store_Local, declare_local(c, n.name, prog.t_error, n.line))
	} else {
		emit(c, .Pop)
	}
	stmt(c, n.c)
	pop_scope(c)
	c.handlers -= 1
	if deep do c.deep_handlers -= 1
	c.line = n.line
	if has_value {
		patch(c, ok, here(c))
		return result
	}
	done := emit(c, .Jmp)
	patch(c, ok, here(c))
	emit(c, .Pop)
	patch(c, done, here(c))
	return prog.t_void
}

@(private)
end_loop :: proc(c: ^Compiler, cont_target, break_target: int) {
	lp := pop(&c.loops)
	for j in lp.breaks do patch(c, j, break_target)
	for j in lp.continues do patch(c, j, cont_target)
}

@(private)
compile_for_each :: proc(c: ^Compiler, n: ^Node) {
	push_scope(c)
	if n.a.kind == .Range {
		compile_for_range(c, n)
		return
	}
	seq_t, can_fail := compile_source(c, n.a)
	if _, _, is_iter := iter_elem(seq_t); is_iter && !c.failed {
		compile_for_each_iter(c, n, seq_t, can_fail)
		return
	}
	if seq_t.kind == .Map {
		compile_for_each_map(c, n, seq_t)
		return
	}
	if seq_t.kind == .String {
		compile_for_each_string(c, n)
		return
	}
	elem_t: ^Type
	#partial switch seq_t.kind {
	case .Slice, .Fixed_Array: elem_t = seq_t.elem
	case .Binary: elem_t = c.prog.t_int // for (int b : data)
	case:
		c_error(c, n.line, "cannot iterate over '%s'", type_name(seq_t))
		pop_scope(c)
		return
	}
	seq_slot := alloc_slot(c, false, seq_t)
	emit(c, .Store_Local, seq_slot)
	idx_slot := alloc_slot(c, false, c.prog.t_int)
	emit_int(c, 0)
	emit(c, .Store_Local, idx_slot)
	loop_ctx := new_loop(c)

	top := here(c)
	emit(c, .Load_Local, idx_slot)
	emit(c, .Load_Local, seq_slot)
	emit(c, .Len)
	emit(c, .Lt_I)
	jf := emit(c, .Jmp_False)

	push_scope(c)
	// for (T x : seq)  or  for (int i, T x : seq)
	elem_texpr := n.texpr
	elem_name := n.name
	if n.c != nil {
		if n.texpr != nil {
			it := resolve_type(c, n.texpr)
			if it.kind != .Int do c_error(c, n.line, "the index variable of a two-variable loop over '%s' is an int", type_name(seq_t))
		}
		emit(c, .Load_Local, idx_slot)
		emit(c, .Store_Local, declare_local(c, n.name, c.prog.t_int, n.line))
		elem_texpr = n.c.texpr
		elem_name = n.c.name
	}
	var_t := elem_t
	if elem_texpr != nil do var_t = resolve_type(c, elem_texpr)
	emit(c, .Load_Local, seq_slot)
	emit(c, .Load_Local, idx_slot)
	emit(c, Op.Index if (seq_t.kind == .Slice || seq_t.kind == .Fixed_Array) else Op.Str_Index)
	coerce(c, elem_t, var_t, n.line)
	var_slot := declare_local(c, elem_name, var_t, n.line)
	emit(c, .Store_Local, var_slot)

	append(&c.loops, loop_ctx)
	stmt(c, n.b)
	cont := here(c)
	pop_scope(c) // releases the loop variable every iteration

	emit(c, .Load_Local, idx_slot)
	emit_int(c, 1)
	emit(c, .Add_I)
	emit(c, .Store_Local, idx_slot)
	emit(c, .Jmp, top)
	end_loop(c, cont, here(c))
	patch(c, jf, here(c))
	emit(c, .Clear_Local, var_slot) // in case the loop was left with break
	pop_scope(c) // releases the hidden reference to the sequence
}

@(private)
compound_op :: proc(c: ^Compiler, op: Tok, t: ^Type, line: int) -> Op {
	if (t.kind == .String || t.kind == .Binary) && op == .PlusEq do return .Concat
	if t.kind == .Rune {
		#partial switch op {
		case .PlusEq:  return .Add_I
		case .MinusEq: return .Sub_I
		}
	}
	if t.kind == .Int {
		uns := is_unsigned_scalar(t.scalar)
		#partial switch op {
		case .PlusEq:    return .Add_I
		case .MinusEq:   return .Sub_I
		case .StarEq:    return .Mul_I
		case .SlashEq:   return .Div_U if uns else .Div_I
		case .PercentEq: return .Mod_U if uns else .Mod_I
		}
	}
	if t.kind == .Float {
		#partial switch op {
		case .PlusEq:    return .Add_F
		case .MinusEq:   return .Sub_F
		case .StarEq:    return .Mul_F
		case .SlashEq:   return .Div_F
		case .PercentEq: return .Mod_F
		}
	}
	c_error(c, line, "compound assignment is not defined for '%s'", type_name(t))
	return .Nop
}

// --- lvalues -------------------------------------------------------------------------

@(private)
lv_prepare :: proc(c: ^Compiler, n: ^Node) -> (lv: LValue, ok: bool) {
	prog := c.prog
	#partial switch n.kind {
	case .Ident:
		if l, found := lookup(c, n.name); found {
			if l.is_const {
				c_error(c, n.line, "cannot assign to constant '%s'", n.name)
				return
			}
			return LValue{.Local, l.slot, l.type, nil}, true
		}
		if c.is_lambda && n.name != "this" && !hides_outer(c.this_type, c.this_slot, n.name) {
			if i, _ := capture_at(c, len(c.outer), n.name); i >= 0 {
				c_error(c, n.line, "'%s' is captured by value and can't be assigned in the lambda (capture a class and change its fields instead)", n.name)
				return
			}
		}
		if c.this_type != nil {
			if fi := field_index(c.this_type, n.name); fi >= 0 {
				if c.this_type.is_value {
					c_error(c, n.line, "cannot mutate field '%s' of value struct '%s' inside a method; return a modified copy with 'this with {{ %s = ... }}', or use 'class' for mutable reference types", n.name, type_name(c.this_type), n.name)
					return
				}
				emit_this(c, n.line)
				if c.this_type.kind == .Interface {
					return LValue{.Iface_Field, program_name_index(prog, n.name), c.this_type.fields[fi].type, nil}, true
				}
				return LValue{.Field, fi, c.this_type.fields[fi].type, nil}, true
			}
		}
		if g, found := find_global(c, n.name); found {
			if prog.globals[g].is_const {
				c_error(c, n.line, "cannot assign to constant '%s'", n.name)
				return
			}
			return LValue{.Global, g, prog.globals[g].type, nil}, true
		}
		c_error(c, n.line, "unknown variable '%s'", n.name)
		return

	case .Member:
		if key, is_mod := module_key(c, n.a); is_mod {
			if g, found := prog.global_by_name[fmt.tprintf("%s.%s", key, n.name)]; found {
				if prog.globals[g].is_const {
					c_error(c, n.line, "cannot assign to constant '%s.%s'", n.a.name, n.name)
					return
				}
				return LValue{.Global, g, prog.globals[g].type, nil}, true
			}
			c_error(c, n.line, "module '%s' has no variable '%s'", n.a.name, n.name)
			return
		}
		is_val_parent, parent_lv, bt, base_ok := lv_prepare_field_base(c, n.a)
		if !base_ok || c.failed do return
		if bt.kind == .Table do bt = bt.key
		if bt.kind == .Struct {
			if fi := field_index(bt, n.name); fi >= 0 {
				if bt.is_value {
					if !is_val_parent {
						c_error(c, n.line, "cannot assign to field '%s' of temporary value struct '%s'", n.name, type_name(bt))
						return
					}
					p := new(LValue)
					p^ = parent_lv
					return LValue{.Value_Field, fi, bt.fields[fi].type, p}, true
				}
				return LValue{.Field, fi, bt.fields[fi].type, nil}, true
			}
			c_error(c, n.line, "'%s' has no field '%s'", type_name(bt), n.name)
			return
		}
		if bt.kind == .Interface {
			if fi := field_index(bt, n.name); fi >= 0 {
				return LValue{.Iface_Field, program_name_index(prog, n.name), bt.fields[fi].type, nil}, true
			}
		}
		if n.name == "len" && (bt.kind == .Slice || bt.kind == .Fixed_Array || bt.kind == .String || bt.kind == .Binary) {
			c_error(c, n.line, "'len' is read-only")
			return
		}
		c_error(c, n.line, "cannot assign to '%s' of '%s'", n.name, type_name(bt))
		return

	case .Index:
		if n.a.kind == .Ident {
			if l, found := lookup(c, n.a.name); found && l.type.kind == .Slice && !is_packed_slice(l.type.elem) {
				expr_to_int_index(c, n.b)
				return LValue{.Index_Local, l.slot, l.type.elem, nil}, true
			}
		}
		is_val_parent, parent_lv, bt, base_ok := lv_prepare_field_base(c, n.a)
		if !base_ok || c.failed do return
		if bt.kind == .Fixed_Array {
			if !is_val_parent {
				c_error(c, n.line, "cannot assign to element of temporary fixed array '%s'", type_name(bt))
				return
			}
			expr_to_int_index(c, n.b)
			if c.failed do return
			idx_slot := alloc_slot(c, true)
			emit(c, .Store_Local_Val, idx_slot)
			p := new(LValue)
			p^ = parent_lv
			return LValue{.Value_Index, idx_slot, bt.elem, p}, true
		}
		if bt.kind == .Slice {
			expr_to_int_index(c, n.b)
			return LValue{.Index, 0, bt.elem, nil}, true
		}
		if bt.kind == .Map {
			expr_to(c, n.b, bt.key)
			return LValue{.Map_Index, 0, bt.elem, nil}, true
		}
		if bt.kind == .String {
			c_error(c, n.line, "strings are immutable")
		} else if bt.kind == .Binary {
			c_error(c, n.line, "binaries are immutable")
		} else {
			c_error(c, n.line, "cannot index '%s'", type_name(bt))
		}
		return

	case .This:
		c_error(c, n.line, "cannot assign to 'this'")
		return
	}
	c_error(c, n.line, "expression is not assignable")
	return
}

// Prepares the receiver `n` of a field or element assignment (`n.field = rhs` / `n[i] = rhs`).
// If `n` evaluates to a value struct or fixed array, prepares `n` as an assignable LValue
// (rejecting const/rvalue/this-struct bases) and returns is_val_parent = true.
// Otherwise evaluates `n` onto the stack as a regular container reference.
@(private)
lv_prepare_field_base :: proc(c: ^Compiler, n: ^Node) -> (is_val_parent: bool, parent_lv: LValue, bt: ^Type, ok: bool) {
	prog := c.prog
	#partial switch n.kind {
	case .Ident:
		var_t: ^Type
		if l, found := lookup(c, n.name); found {
			var_t = l.type
		} else if c.this_type != nil && field_index(c.this_type, n.name) >= 0 {
			var_t = c.this_type.fields[field_index(c.this_type, n.name)].type
		} else if g, found := find_global(c, n.name); found {
			var_t = prog.globals[g].type
		}
		if is_value_agg(var_t) {
			lv, lv_ok := lv_prepare(c, n)
			return true, lv, var_t, lv_ok
		}
		bt = expr(c, n, nil)
		return false, {}, bt, !c.failed

	case .This:
		if c.this_type != nil && c.this_type.is_value {
			c_error(c, n.line, "cannot mutate field of value struct '%s' via 'this'; return a modified copy with 'this with {{ ... }}', or use 'class' for mutable reference types", type_name(c.this_type))
			return false, {}, nil, false
		}
		bt = expr(c, n, nil)
		return false, {}, bt, !c.failed

	case .Member:
		if key, is_mod := module_key(c, n.a); is_mod {
			if g, found := prog.global_by_name[fmt.tprintf("%s.%s", key, n.name)]; found {
				gt := prog.globals[g].type
				if is_value_agg(gt) {
					lv, lv_ok := lv_prepare(c, n)
					return true, lv, gt, lv_ok
				}
			}
			bt = expr(c, n, nil)
			return false, {}, bt, !c.failed
		}
		sub_is_val, sub_parent, sub_bt, sub_ok := lv_prepare_field_base(c, n.a)
		if !sub_ok || c.failed do return false, {}, nil, false
		if sub_bt.kind == .Table do sub_bt = sub_bt.key
		if sub_bt.kind == .Struct {
			fi := field_index(sub_bt, n.name)
			if fi < 0 {
				c_error(c, n.line, "'%s' has no field '%s'", type_name(sub_bt), n.name)
				return false, {}, nil, false
			}
			ft := sub_bt.fields[fi].type
			if is_value_agg(ft) {
				if sub_is_val {
					p := new(LValue)
					p^ = sub_parent
					return true, LValue{.Value_Field, fi, ft, p}, ft, true
				}
				return true, LValue{.Field, fi, ft, nil}, ft, true
			}
			// ft is a class / slice / map / interface: consume container and leave ft on stack.
			if sub_is_val do lv_consume(c, sub_parent)
			emit(c, .Field, fi)
			return false, {}, ft, true
		}
		if sub_bt.kind == .Interface {
			fi := field_index(sub_bt, n.name)
			if fi < 0 {
				c_error(c, n.line, "'%s' has no field '%s'", type_name(sub_bt), n.name)
				return false, {}, nil, false
			}
			ft := sub_bt.fields[fi].type
			ni := program_name_index(prog, n.name)
			if is_value_agg(ft) {
				return true, LValue{.Iface_Field, ni, ft, nil}, ft, true
			}
			emit(c, .Iface_Field, ni)
			return false, {}, ft, true
		}
		c_error(c, n.line, "'%s' has no field '%s'", type_name(sub_bt), n.name)
		return false, {}, nil, false

	case .Index:
		if n.a.kind == .Ident {
			if l, found := lookup(c, n.a.name); found && l.type.kind == .Slice && !is_packed_slice(l.type.elem) {
				expr_to_int_index(c, n.b)
				if c.failed do return false, {}, nil, false
				if is_value_agg(l.type.elem) {
					return true, LValue{.Index_Local, l.slot, l.type.elem, nil}, l.type.elem, true
				}
				emit(c, .Index_Local, l.slot, 1 if is_prim_val(l.type.elem) else 0)
				return false, {}, l.type.elem, true
			}
		}
		sub_is_val, sub_parent, abt, sub_ok := lv_prepare_field_base(c, n.a)
		if !sub_ok || c.failed do return false, {}, nil, false
		if abt.kind == .Fixed_Array {
			expr_to_int_index(c, n.b)
			if c.failed do return false, {}, nil, false
			if is_value_agg(abt.elem) {
				if !sub_is_val {
					c_error(c, n.line, "cannot mutate element of temporary fixed array '%s'", type_name(abt))
					return false, {}, nil, false
				}
				idx_slot := alloc_slot(c, true)
				emit(c, .Store_Local_Val, idx_slot)
				p := new(LValue)
				p^ = sub_parent
				return true, LValue{.Value_Index, idx_slot, abt.elem, p}, abt.elem, true
			}
			if sub_is_val {
				idx_slot := alloc_slot(c, true)
				emit(c, .Store_Local_Val, idx_slot)
				lv_consume(c, sub_parent)
				emit(c, .Load_Local_Val, idx_slot)
			}
			emit(c, .Index)
			return false, {}, abt.elem, true
		}
		if abt.kind == .Slice {
			expr_to_int_index(c, n.b)
			if c.failed do return false, {}, nil, false
			if is_value_agg(abt.elem) {
				return true, LValue{.Index, 0, abt.elem, nil}, abt.elem, true
			}
			emit(c, .Index)
			return false, {}, abt.elem, true
		}
		if abt.kind == .Map {
			expr_to(c, n.b, abt.key)
			if c.failed do return false, {}, nil, false
			if is_value_agg(abt.elem) {
				return true, LValue{.Map_Index, 0, abt.elem, nil}, abt.elem, true
			}
			emit(c, .Map_Get)
			return false, {}, abt.elem, true
		}
		c_error(c, n.line, "cannot index '%s'", type_name(abt))
		return false, {}, nil, false
	}
	bt = expr(c, n, nil)
	return false, {}, bt, !c.failed
}

// Loads the current value, consuming the container on the stack.
@(private)
lv_consume :: proc(c: ^Compiler, lv: LValue) {
	switch lv.kind {
	case .Local:       emit(c, Op.Load_Local_Val if is_prim_val(lv.type) else Op.Load_Local, lv.slot)
	case .Global:      emit(c, .Load_Global, lv.slot)
	case .Field:       emit(c, .Field, lv.slot)
	case .Iface_Field: emit(c, .Iface_Field, lv.slot)
	case .Index:       emit(c, .Index)
	case .Index_Local: emit(c, .Index_Local, lv.slot, 1 if is_prim_val(lv.type) else 0)
	case .Map_Index:   emit(c, .Map_Get)
	case .Value_Field: lv_consume(c, lv.parent^); emit(c, .Field, lv.slot)
	case .Value_Index: lv_consume(c, lv.parent^); emit(c, .Load_Local_Val, lv.slot); emit(c, .Index)
	}
}

// Loads the current value, keeping the container on the stack for lv_store.
@(private)
lv_load :: proc(c: ^Compiler, lv: LValue) {
	switch lv.kind {
	case .Local:       emit(c, Op.Load_Local_Val if is_prim_val(lv.type) else Op.Load_Local, lv.slot)
	case .Global:      emit(c, .Load_Global, lv.slot)
	case .Field:       emit(c, .Dup, 1); emit(c, .Field, lv.slot)
	case .Iface_Field: emit(c, .Dup, 1); emit(c, .Iface_Field, lv.slot)
	case .Index:       emit(c, .Dup, 2); emit(c, .Index)
	case .Index_Local: emit(c, .Dup, 1); emit(c, .Index_Local, lv.slot, 1 if is_prim_val(lv.type) else 0)
	case .Map_Index:   emit(c, .Dup, 2); emit(c, .Map_Get)
	case .Value_Field: lv_load(c, lv.parent^); emit(c, .Field, lv.slot)
	case .Value_Index: lv_load(c, lv.parent^); emit(c, .Load_Local_Val, lv.slot); emit(c, .Index)
	}
}

// Stores the value on top of the stack, consuming the container.
@(private)
lv_store :: proc(c: ^Compiler, lv: LValue) {
	switch lv.kind {
	case .Local:       emit(c, Op.Store_Local_Val if is_prim_val(lv.type) else Op.Store_Local, lv.slot)
	case .Global:      emit(c, .Store_Global, lv.slot)
	case .Field:       emit(c, .Set_Field, lv.slot)
	case .Iface_Field: emit(c, .Iface_Set_Field, lv.slot)
	case .Index:       emit(c, .Set_Index)
	case .Index_Local: emit(c, .Set_Index_Local, lv.slot, 1 if is_prim_val(lv.type) else 0)
	case .Map_Index:   emit(c, .Map_Set)
	case .Value_Field:
		// Save RHS value in a temp local so parent container is exposed on top of stack.
		is_prim := is_prim_val(lv.type)
		tmp := alloc_slot(c, is_prim)
		emit(c, Op.Store_Local_Val if is_prim else Op.Store_Local, tmp)
		if lv.parent.kind == .Local {
			if is_prim_val(lv.parent.type) {
				emit(c, .Load_Local_Val, lv.parent.slot)
			} else {
				// Move out of local so unaliased value structs stay at rc == 1 (zero-alloc CoW).
				emit(c, .Take_Local, lv.parent.slot)
			}
		} else {
			lv_load(c, lv.parent^)
		}
		if is_prim {
			emit(c, .Load_Local_Val, tmp)
		} else {
			emit(c, .Take_Local, tmp)
		}
		emit(c, .Set_Val_Field, lv.slot)
		lv_store(c, lv.parent^)
	case .Value_Index:
		is_prim := is_prim_val(lv.type)
		tmp := alloc_slot(c, is_prim)
		emit(c, Op.Store_Local_Val if is_prim else Op.Store_Local, tmp)
		if lv.parent.kind == .Local {
			if is_prim_val(lv.parent.type) {
				emit(c, .Load_Local_Val, lv.parent.slot)
			} else {
				emit(c, .Take_Local, lv.parent.slot)
			}
		} else {
			lv_load(c, lv.parent^)
		}
		emit(c, .Load_Local_Val, lv.slot)
		if is_prim {
			emit(c, .Load_Local_Val, tmp)
		} else {
			emit(c, .Take_Local, tmp)
		}
		emit(c, .Set_Val_Index)
		lv_store(c, lv.parent^)
	}
}

// --- expressions ------------------------------------------------------------------------

@(private)
expr_to_int_index :: proc(c: ^Compiler, n: ^Node) {
	t := expr(c, n, c.prog.t_int)
	if c.failed do return
	if t.kind != .Int {
		c_error(c, n.line, "expected an integer index, got '%s'", type_name(t))
	}
}

@(private)
is_int_lit_node :: proc(n: ^Node) -> bool {
	return n.kind == .Int_Lit || (n.kind == .Unary && n.op == .Minus && n.a.kind == .Int_Lit)
}

@(private)
is_float_lit_node :: proc(n: ^Node) -> bool {
	return n.kind == .Float_Lit || (n.kind == .Unary && n.op == .Minus && n.a.kind == .Float_Lit)
}

// Emits an integer literal (possibly negated) adapted to `want`, range-checking sized types.
@(private)
emit_int_lit_as :: proc(c: ^Compiler, n: ^Node, want: ^Type, negated: bool) -> ^Type {
	prog := c.prog
	if want != nil && want.kind == .Float {
		fv := -f64(n.uval) if negated else f64(n.uval)
		if want.scalar == .F32 {
			emit(c, .Const_Val, const_value(c, val_float(f64(f32(fv)))))
			return prog.t_f32
		}
		emit(c, .Const_Val, const_value(c, val_float(fv)))
		return prog.t_float
	}
	if want != nil && want.kind == .Int {
		if is_unsigned_scalar(want.scalar) {
			if negated && n.uval != 0 {
				c_error(c, n.line, "negative integer literal does not fit in unsigned '%s'", type_name(want))
				return want
			}
			max_u: u64
			switch want.scalar {
			case .U8:  max_u = 0xFF
			case .U16: max_u = 0xFFFF
			case .U32: max_u = 0xFFFF_FFFF
			case .U64: max_u = 0xFFFF_FFFF_FFFF_FFFF
			case .None, .I8, .I16, .I32, .I64, .F32, .F64, .Bool:
			}
			if n.uval > max_u {
				c_error(c, n.line, "integer literal %d does not fit in '%s' (0..%d)", n.uval, type_name(want), max_u)
				return want
			}
			emit(c, .Const_Val, const_value(c, val_uint(n.uval)))
			return want
		}
		// Signed target (i8, i16, i32, i64 / int)
		if negated {
			if n.uval > 0x8000_0000_0000_0000 {
				c_error(c, n.line, "integer literal -%d does not fit in '%s'", n.uval, type_name(want))
				return want
			}
			iv := i64(0 - n.uval)
			min_s: i64
			switch want.scalar {
			case .I8:  min_s = -128
			case .I16: min_s = -32768
			case .I32: min_s = -2147483648
			case .I64, .None: min_s = min(i64)
			case .U8, .U16, .U32, .U64, .F32, .F64, .Bool:
			}
			if iv < min_s {
				c_error(c, n.line, "integer literal %d does not fit in '%s'", iv, type_name(want))
				return want
			}
			emit_int(c, iv)
			return want
		}
		max_s: u64
		switch want.scalar {
		case .I8:  max_s = 127
		case .I16: max_s = 32767
		case .I32: max_s = 2147483647
		case .I64, .None: max_s = 0x7FFF_FFFF_FFFF_FFFF
		case .U8, .U16, .U32, .U64, .F32, .F64, .Bool:
		}
		if n.uval > max_s {
			c_error(c, n.line, "integer literal %d does not fit in '%s'", n.uval, type_name(want))
			return want
		}
		emit_int(c, i64(n.uval))
		return want
	}
	// Default (want is nil, Rune, Any, etc.)
	if negated {
		if n.uval > 0x8000_0000_0000_0000 {
			c_error(c, n.line, "integer literal -%d overflows 64-bit signed int", n.uval)
			return prog.t_int
		}
		emit_int(c, i64(0 - n.uval))
		return prog.t_int
	}
	if n.is_u64 {
		emit(c, .Const_Val, const_value(c, val_uint(n.uval)))
		return prog.t_u64
	}
	emit_int(c, n.ival)
	if want != nil && want.kind == .Rune do return prog.t_rune // rune r = 65;
	return prog.t_int
}

@(private)
expr_to :: proc(c: ^Compiler, n: ^Node, want: ^Type) {
	have := expr_raw(c, n, want)
	if !c.failed do coerce(c, have, want, n.line)
}

// An expression whose value is used: never a T!.
@(private)
expr :: proc(c: ^Compiler, n: ^Node, want: ^Type) -> ^Type {
	t := expr_raw(c, n, want)
	if t.kind == .Result {
		unhandled(c, t, n.line)
		return c.prog.t_void
	}
	return t
}

// Any expression; the caller deals with a T!.
@(private)
expr_raw :: proc(c: ^Compiler, n: ^Node, want: ^Type) -> ^Type {
	prog := c.prog
	if c.failed do return prog.t_void
	c.line = n.line

	#partial switch n.kind {
	case .Int_Lit:
		return emit_int_lit_as(c, n, want, false)

	case .Char_Lit:
		// 'é' is a rune; like an untyped Odin constant it becomes an int
		// where an int is expected (comparing with s[i], int c = 'a').
		emit_int(c, n.ival)
		if want != nil && want.kind == .Int do return prog.t_int
		return prog.t_rune

	case .Float_Lit:
		if want != nil && want.kind == .Float && want.scalar == .F32 {
			emit(c, .Const_Val, const_value(c, val_float(f64(f32(n.fval)))))
			return prog.t_f32
		}
		emit(c, .Const_Val, const_value(c, val_float(n.fval)))
		return prog.t_float

	case .Str_Lit:
		emit_str(c, n.sval)
		return prog.t_string

	case .Bool_Lit:
		emit(c, .Const_Val, const_value(c, val_bool(n.bval)))
		return prog.t_bool

	case .Null_Lit:
		emit(c, .Push_Nil)
		return prog.t_null

	case .Enum_Sel:
		if want == nil || want.kind != .Enum {
			c_error(c, n.line, "cannot tell which enum '.%s' belongs to; write it as Type.%s", n.name, n.name)
			return prog.t_void
		}
		v, ok := enum_value(want, n.name)
		if !ok {
			c_error(c, n.line, "enum '%s' has no member '%s'", want.name, n.name)
			return prog.t_void
		}
		emit_int(c, v)
		return want

	case .Like:
		expr_to(c, n.a, prog.t_string)
		emit_glob(c, n.sval, n.bval, 0, 0, n.line)
		return prog.t_bool

	case .Ident:
		if l, ok := lookup(c, n.name); ok {
			if c.escape_depth > 0 && l.is_param {
				for &m in c.slice_muts {
					if m.slot == l.slot do m.saved = true
				}
			}
			emit(c, Op.Load_Local_Val if is_prim_val(l.type) else Op.Load_Local, l.slot)
			return l.type
		}
		if c.is_lambda && !hides_outer(c.this_type, c.this_slot, n.name) {
			if i, t := capture_at(c, len(c.outer), n.name); i >= 0 {
				emit_capture(c, i)
				return t
			}
		}
		if c.this_type != nil {
			if fi := field_index(c.this_type, n.name); fi >= 0 {
				emit_this(c, n.line)
				if c.this_type.kind == .Interface do emit(c, .Iface_Field, program_name_index(prog, n.name))
				else do emit(c, .Field, fi)
				return c.this_type.fields[fi].type
			}
			if m := find_method(c.this_type, n.name); m != nil {
				// a method name alone is a delegate bound to this
				emit_this(c, n.line)
				if c.this_type.kind == .Interface do emit(c, .Make_Bound_Iface, program_name_index(prog, n.name), len(m.params))
				else do emit(c, .Make_Bound, m.func.index)
				return func_type_of(prog, m.params, m.ret)
			}
		}
		if g, ok := find_global(c, n.name); ok {
			emit(c, .Load_Global, g)
			return prog.globals[g].type
		}
		if f, ok := find_func(c, n.name); ok {
			// a function name alone is a function value
			emit(c, .Const, const_value(c, func_ref(f)))
			return func_type_of(prog, f.params[:], f.ret, f.has_this)
		}
		if _, ok := find_generic_func(c, n.name); ok {
			c_error(c, n.line, "'%s' is a generic function and must be called with arguments or explicit type arguments", n.name)
			return prog.t_void
		}
		if c.mod != nil && n.name in c.mod.aliases {
			c_error(c, n.line, "'%s' is a module; use one of its names: %s.name", n.name, n.name)
			return prog.t_void
		}
		c_error(c, n.line, "unknown identifier '%s'", n.name)
		return prog.t_void

	case .This:
		if c.this_type == nil {
			c_error(c, n.line, "'this' outside of a method")
			return prog.t_void
		}
		emit_this(c, n.line)
		return c.this_type

	case .Lambda:
		return compile_lambda(c, n, want)

	case .Query:
		return compile_query(c, n, want)

	case .Spawn:
		want_fn := func_type_of(prog, []^Type{prog.t_queue, prog.t_any}, prog.t_void)
		ft := expr(c, n.a, want_fn)
		if c.failed do return prog.t_void
		if ft != want_fn {
			c_error(c, n.line, "spawn needs a function like `void worker(MessageQueue io, Any state)`, got '%s'", type_name(ft))
			return prog.t_void
		}
		if n.b != nil {
			expr_to(c, n.b, prog.t_any)
		} else {
			emit(c, .Push_Nil)
		}
		emit(c, .Spawn)
		return prog.t_queue

	case .Unary:
		if n.op == .Minus && n.a.kind == .Int_Lit {
			return emit_int_lit_as(c, n.a, want, true)
		}
		if n.op == .Minus && n.a.kind == .Float_Lit {
			fv := -n.a.fval
			if want != nil && want.kind == .Float && want.scalar == .F32 {
				emit(c, .Const_Val, const_value(c, val_float(f64(f32(fv)))))
				return prog.t_f32
			}
			emit(c, .Const_Val, const_value(c, val_float(fv)))
			return prog.t_float
		}
		t := expr(c, n.a, want)
		#partial switch n.op {
		case .Minus:
			if t.kind == .Int {
				if is_unsigned_scalar(t.scalar) {
					c_error(c, n.line, "cannot negate unsigned '%s'", type_name(t))
					return prog.t_void
				}
				emit(c, .Neg_I)
				if is_narrow_scalar(t.scalar) do emit(c, .Narrow, int(t.scalar))
				return t
			}
			if t.kind == .Float {
				emit(c, .Neg_F)
				if t.scalar == .F32 do emit(c, .Narrow, int(Scalar_Kind.F32))
				return t
			}
		case .Bang:
			if t.kind == .Bool { emit(c, .Not); return t }
		case .Tilde:
			if t.kind == .Int {
				emit(c, .BNot)
				if is_narrow_scalar(t.scalar) do emit(c, .Narrow, int(t.scalar))
				return t
			}
		}
		c_error(c, n.line, "invalid operand '%s' for unary operator", type_name(t))
		return prog.t_void

	case .Try:
		return compile_try(c, n)

	case .Else:
		return compile_else(c, n, want, true)

	case .Binary:
		return compile_binary(c, n)

	case .Ternary:
		expr_to(c, n.a, prog.t_bool)
		jf := emit(c, .Jmp_False)
		t := expr_raw(c, n.b, want)
		if want != nil && t != want && !c.failed {
			coerce(c, t, want, n.line)
			hint_result(c, t, want)
			t = want
		}
		jend := emit(c, .Jmp)
		patch(c, jf, here(c))
		if t != nil && t.kind == .Result {
			other := expr_raw(c, n.c, t)
			if other != t && !c.failed {
				coerce(c, other, t, n.line)
				hint_result(c, other, t)
			}
		} else {
			expr_to(c, n.c, t)
		}
		patch(c, jend, here(c))
		return t

	case .Call:
		return compile_call(c, n)

	case .Index:
		saved_esc := c.escape_depth
		c.escape_depth = 0
		defer c.escape_depth = saved_esc
		if n.a.kind == .Ident {
			if l, ok := lookup(c, n.a.name); ok && l.type.kind == .Slice && !is_packed_slice(l.type.elem) {
				expr_to_int_index(c, n.b)
				emit(c, .Index_Local, l.slot, 1 if is_prim_val(l.type.elem) else 0)
				return l.type.elem
			}
		}
		bt := expr(c, n.a, nil)
		if bt.kind == .Map {
			expr_to(c, n.b, bt.key)
			emit(c, .Map_Get)
			return bt.elem
		}
		expr_to_int_index(c, n.b)
		#partial switch bt.kind {
		case .Slice, .Fixed_Array: emit(c, .Index); return bt.elem
		case .String, .Binary: emit(c, .Str_Index); return prog.t_int
		}
		c_error(c, n.line, "cannot index '%s'", type_name(bt))
		return prog.t_void

	case .Slice:
		bt := expr(c, n.a, nil)
		if bt.kind == .Fixed_Array {
			flags := 0
			if n.b != nil { expr_to_int_index(c, n.b); flags |= 1 }
			if n.c != nil { expr_to_int_index(c, n.c); flags |= 2 }
			st := slice_of(prog, bt.elem)
			emit(c, .Fixed_To_Slice, st.index, flags)
			return st
		}
		if bt.kind != .Slice && bt.kind != .String && bt.kind != .Binary {
			c_error(c, n.line, "cannot slice '%s'", type_name(bt))
			return prog.t_void
		}
		flags := 0
		if n.b != nil { expr_to_int_index(c, n.b); flags |= 1 }
		if n.c != nil { expr_to_int_index(c, n.c); flags |= 2 }
		emit(c, .Slice, flags)
		return bt

	case .Member:
		if key, is_mod := module_key(c, n.a); is_mod {
			// module.global / module.function
			full := fmt.tprintf("%s.%s", key, n.name)
			if g, ok := prog.global_by_name[full]; ok {
				emit(c, .Load_Global, g)
				return prog.globals[g].type
			}
			if f, ok := prog.func_by_name[full]; ok {
				emit(c, .Const, const_value(c, func_ref(f)))
				return func_type_of(prog, f.params[:], f.ret, f.has_this)
			}
			if _, ok := c.generic_funcs[full]; ok {
				c_error(c, n.line, "'%s.%s' is a generic function and must be called with arguments or explicit type arguments", n.a.name, n.name)
				return prog.t_void
			}
			if _, ok := prog.type_by_name[full]; ok {
				c_error(c, n.line, "'%s.%s' is a type, not a value", n.a.name, n.name)
			} else {
				c_error(c, n.line, "module '%s' has no '%s'", n.a.name, n.name)
			}
			return prog.t_void
		}
		if st := struct_type_named(c, n.a); st != nil {
			// Type.method: the method as a function taking the receiver first
			if m := find_method(st, n.name); m != nil {
				emit(c, .Const, const_value(c, func_ref(m.func)))
				return unbound_method_type(c, st, m)
			}
			c_error(c, n.line, "'%s' has no method '%s'", st.name, n.name)
			return prog.t_void
		}
		if et := enum_type_named(c, n.a); et != nil {
			v, ok := enum_value(et, n.name)
			if !ok {
				if lt := compile_enum_list(c, et, n.name); lt != nil do return lt
				c_error(c, n.line, "enum '%s' has no member '%s'", et.name, n.name)
				return prog.t_void
			}
			emit_int(c, v)
			return et
		}
		saved_esc := c.escape_depth
		c.escape_depth = 0
		bt := expr(c, n.a, nil)
		c.escape_depth = saved_esc
		if (bt.kind == .String || bt.kind == .Binary || bt.kind == .Slice || bt.kind == .Fixed_Array || bt.kind == .Map) && n.name == "len" {
			emit(c, .Len)
			return prog.t_int
		}
		if bt.kind == .Enum {
			switch n.name {
			case "name", "description":
				emit(c, .Enum_Str, bt.index, 1 if n.name == "description" else 0)
				return prog.t_string
			case "value":
				return prog.t_int // it is one already
			}
			c_error(c, n.line, "an enum value has .name, .value and .description, no '%s'", n.name)
			return prog.t_void
		}
		if bt.kind == .Table do bt = bt.key
		if bt.kind == .Struct {
			if fi := field_index(bt, n.name); fi >= 0 {
				emit(c, .Field, fi)
				return bt.fields[fi].type
			}
			if m := find_method(bt, n.name); m != nil {
				// obj.method without a call: a delegate bound to obj
				emit(c, .Make_Bound, m.func.index)
				return func_type_of(prog, m.params, m.ret)
			}
		}
		if bt.kind == .Type {
			if f, ok := prog.func_by_name[fmt.tprintf("__type_%s", n.name)]; ok && len(f.params) == 1 && n.name != "create" {
				emit(c, .Call, f.index, 1) // t.name, t.fields, ...: see reflect.odin
				return f.ret
			}
		}
		if bt.kind == .Interface {
			if fi := field_index(bt, n.name); fi >= 0 {
				emit(c, .Iface_Field, program_name_index(prog, n.name))
				return bt.fields[fi].type
			}
			if m := find_method(bt, n.name); m != nil {
				emit(c, .Make_Bound_Iface, program_name_index(prog, n.name), len(m.params))
				return func_type_of(prog, m.params, m.ret)
			}
		}
		c_error(c, n.line, "'%s' has no field '%s'", type_name(bt), n.name)
		return prog.t_void

	case .Array_Lit:
		return compile_array_lit(c, n, want)

	case .With:
		st := expr(c, n.a, want)
		if c.failed do return prog.t_void
		if st.kind == .Table do st = st.key
		if st.kind != .Struct {
			c_error(c, n.line, "'with' requires a struct or class, got '%s'", type_name(st))
			return prog.t_void
		}
		emit(c, .Copy_Struct)
		seen := make([]bool, len(st.fields), context.temp_allocator)
		for v, i in n.list {
			fi := field_index(st, n.names[i])
			if fi < 0 {
				c_error(c, v.line, "'%s' has no field '%s'", type_name(st), n.names[i])
				return prog.t_void
			}
			if seen[fi] {
				c_error(c, v.line, "field '%s' is set twice in 'with'", st.fields[fi].name)
				return prog.t_void
			}
			seen[fi] = true
			expr_to(c, v, st.fields[fi].type)
			emit(c, .Set_Val_Field, fi)
		}
		return st

	case .Struct_Lit:
		if n.a != nil {
			// Spread literal: `Vec2{ ..base, .x = 10 }` or `{ ..base, x = 10 }`
			st: ^Type
			if n.texpr != nil {
				st = resolve_type(c, n.texpr)
			} else if want != nil && want.kind == .Struct {
				st = want
			}
			bt := expr(c, n.a, st)
			if c.failed do return prog.t_void
			if bt.kind == .Table do bt = bt.key
			if st == nil do st = bt
			if st.kind != .Struct {
				c_error(c, n.line, "'%s' is not a struct or class", type_name(st))
				return prog.t_void
			}
			if bt != st {
				c_error(c, n.a.line, "cannot spread '%s' into '%s'", type_name(bt), type_name(st))
				return prog.t_void
			}
			emit(c, .Copy_Struct)
			seen := make([]bool, len(st.fields), context.temp_allocator)
			for v, i in n.list {
				if n.names[i] == "" {
					c_error(c, v.line, "fields after '..base' must be named (e.g. .x = ... or x = ...)")
					return prog.t_void
				}
				fi := field_index(st, n.names[i])
				if fi < 0 {
					c_error(c, v.line, "'%s' has no field '%s'", type_name(st), n.names[i])
					return prog.t_void
				}
				if seen[fi] {
					c_error(c, v.line, "field '%s' is initialised twice", st.fields[fi].name)
					return prog.t_void
				}
				seen[fi] = true
				expr_to(c, v, st.fields[fi].type)
				emit(c, .Set_Val_Field, fi)
			}
			return st
		}
		if n.texpr == nil && want != nil && want.kind == .Map {
			return compile_map_lit(c, n, want)
		}
		for v in n.vals {
			if v != nil {
				c_error(c, n.line, "'key: value' entries need a map type; e.g. map[string]int m = {{\"a\": 1}};")
				return prog.t_void
			}
		}
		st: ^Type
		if n.texpr != nil {
			st = resolve_type(c, n.texpr)
			if st.kind == .Slice || st.kind == .Fixed_Array {
				for name in n.names {
					if name != "" {
						c_error(c, n.line, "designators are only valid for structs and classes")
						return prog.t_void
					}
				}
				return compile_array_lit(c, n, st)
			}
		} else if want != nil && (want.kind == .Slice || want.kind == .Fixed_Array) {
			// `int[] a = {1, 2, 3};` / `f32[4] q = {1, 0, 0, 0};` C-style brace initialiser
			for name in n.names {
				if name != "" {
					c_error(c, n.line, "designators are only valid for structs and classes")
					return prog.t_void
				}
			}
			return compile_array_lit(c, n, want)
		} else if want != nil && want.kind == .Struct {
			st = want
		} else {
			c_error(c, n.line, "cannot infer the type of '{{...}}'; write it as Type{{...}}")
			return prog.t_void
		}
		if st.kind != .Struct {
			c_error(c, n.line, "'%s' is not a struct or class", type_name(st))
			return prog.t_void
		}
		vals := make([]^Node, len(st.fields), context.temp_allocator)
		pos := 0
		for v, i in n.list {
			idx := pos
			if n.names[i] != "" {
				idx = field_index(st, n.names[i])
				if idx < 0 {
					c_error(c, v.line, "'%s' has no field '%s'", st.name, n.names[i])
					return prog.t_void
				}
			}
			if idx >= len(st.fields) {
				c_error(c, v.line, "too many values for '%s'", st.name)
				return prog.t_void
			}
			if vals[idx] != nil {
				c_error(c, v.line, "field '%s' is initialised twice", st.fields[idx].name)
				return prog.t_void
			}
			vals[idx] = v
			pos = idx + 1
		}
		for f, i in st.fields {
			if vals[i] != nil {
				expr_to(c, vals[i], f.type)
			} else {
				emit(c, .Zero, f.type.index)
			}
		}
		emit(c, .Make_Struct, st.index)
		if st.union_owner != nil {
			emit(c, .Make_Union, st.union_owner.index, st.union_variant)
			return st.union_owner
		}
		return st

	case .Make:
		t := resolve_type(c, n.texpr)
		if t.kind != .Slice {
			c_error(c, n.line, "make() needs a slice type like int[], got '%s'", type_name(t))
			return prog.t_void
		}
		expr_to_int_index(c, n.a)
		emit(c, .Make_Slice, t.index)
		return t

	case .Is:
		ft := expr(c, n.a, nil)
		t := resolve_type(c, n.texpr)
		if ft.kind != .Interface {
			c_error(c, n.line, "'is' needs an interface value, got '%s'", type_name(ft))
			return prog.t_void
		}
		emit(c, .Is, t.index)
		return prog.t_bool

	case .Opt_Member:
		bt := expr(c, n.a, nil)
		if c.failed do return prog.t_void
		if !is_ref_type(bt) {
			c_error(c, n.line, "'?.' requires a nullable reference, got '%s'", type_name(bt))
			return prog.t_void
		}
		emit(c, .Dup, 1)
		emit(c, .Push_Nil)
		emit(c, .Eq_Ref)
		jnull := emit(c, .Jmp_True)
		st := bt.key if bt.kind == .Table else bt
		ft: ^Type
		if st.kind == .Struct {
			if fi := field_index(st, n.name); fi >= 0 {
				emit(c, .Field, fi)
				ft = st.fields[fi].type
			} else if m := find_method(st, n.name); m != nil {
				emit(c, .Make_Bound, m.func.index)
				ft = func_type_of(prog, m.params, m.ret)
			} else {
				c_error(c, n.line, "'%s' has no member '%s'", type_name(bt), n.name)
				return prog.t_void
			}
		} else if st.kind == .Interface {
			if fi := field_index(st, n.name); fi >= 0 {
				emit(c, .Iface_Field, program_name_index(prog, n.name))
				ft = st.fields[fi].type
			} else if m := find_method(st, n.name); m != nil {
				emit(c, .Make_Bound_Iface, program_name_index(prog, n.name))
				ft = func_type_of(prog, m.params, m.ret)
			} else {
				c_error(c, n.line, "interface '%s' has no member '%s'", type_name(bt), n.name)
				return prog.t_void
			}
		} else {
			c_error(c, n.line, "cannot access '.%s' on '%s'", n.name, type_name(bt))
			return prog.t_void
		}
		jend := emit(c, .Jmp)
		patch(c, jnull, here(c))
		emit(c, .Pop)
		if is_ref_type(ft) {
			emit(c, .Push_Nil)
		} else {
			emit(c, .Zero, ft.index)
		}
		patch(c, jend, here(c))
		return ft

	case .Opt_Call:
		bt := expr(c, n.a, nil)
		if c.failed do return prog.t_void
		if !is_ref_type(bt) {
			c_error(c, n.line, "'?.' requires a nullable reference, got '%s'", type_name(bt))
			return prog.t_void
		}
		emit(c, .Dup, 1)
		emit(c, .Push_Nil)
		emit(c, .Eq_Ref)
		jnull := emit(c, .Jmp_True)
		st := bt.key if bt.kind == .Table else bt
		ret_t: ^Type
		if st.kind == .Struct {
			if m := find_method(st, n.name); m != nil {
				compile_args(c, n, m.params, n.name, m.defaults, m.func.decl.module if m.func != nil && m.func.decl != nil else nil)
				emit(c, .Call_Method, m.func.index, len(m.params) + 1)
				ret_t = m.ret
			} else if fi := field_index(st, n.name); fi >= 0 && st.fields[fi].type.kind == .Func {
				ret_t = compile_field_call(c, n, st, fi)
			} else {
				c_error(c, n.line, "'%s' has no method '%s'", type_name(bt), n.name)
				return prog.t_void
			}
		} else if st.kind == .Interface {
			if m := find_method(st, n.name); m != nil {
				compile_args(c, n, m.params, n.name, m.defaults, m.module, st.type_env)
				emit(c, .Call_Iface, program_name_index(prog, n.name), len(m.params) + 1)
				ret_t = m.ret
			} else {
				c_error(c, n.line, "interface '%s' has no method '%s'", type_name(bt), n.name)
				return prog.t_void
			}
		} else {
			c_error(c, n.line, "'%s' has no method '%s'", type_name(bt), n.name)
			return prog.t_void
		}
		jend := emit(c, .Jmp)
		patch(c, jnull, here(c))
		emit(c, .Pop)
		if ret_t.kind != .Void {
			if ret_t.kind == .Result {
				if ret_t.elem.kind == .Void {
					emit(c, .Push_Nil)
				} else if is_ref_type(ret_t.elem) {
					emit(c, .Push_Nil)
				} else {
					emit(c, .Zero, ret_t.elem.index)
				}
			} else if is_ref_type(ret_t) {
				emit(c, .Push_Nil)
			} else {
				emit(c, .Zero, ret_t.index)
			}
		}
		patch(c, jend, here(c))
		return ret_t

	case .Assign, .Inc_Dec:
		c_error(c, n.line, "assignments are statements, not expressions")
		return prog.t_void
	}
	c_error(c, n.line, "expected an expression")
	return prog.t_void
}

@(private)
compile_array_lit :: proc(c: ^Compiler, n: ^Node, want: ^Type) -> ^Type {
	prog := c.prog
	if want != nil && want.kind == .Fixed_Array {
		if len(n.list) > want.array_len {
			c_error(c, n.line, "too many elements for '%s' (got %d, max %d)", type_name(want), len(n.list), want.array_len)
			return prog.t_void
		}
		for v in n.list {
			expr_to(c, v, want.elem)
		}
		emit(c, .Make_Fixed_Array, want.index, len(n.list))
		return want
	}
	elem: ^Type
	if want != nil && want.kind == .Slice {
		elem = want.elem
	} else if len(n.list) == 0 {
		c_error(c, n.line, "cannot infer the type of an empty array literal")
		return prog.t_void
	}
	for v, i in n.list {
		if i == 0 && elem == nil {
			elem = expr(c, v, nil)
			if elem.kind == .Void || elem.kind == .Null {
				c_error(c, v.line, "cannot infer the element type of this array literal")
				return prog.t_void
			}
		} else {
			expr_to(c, v, elem)
		}
	}
	st := slice_of(prog, elem)
	emit(c, .Make_Array, st.index, len(n.list))
	return st
}

@(private)
compile_binary :: proc(c: ^Compiler, n: ^Node) -> ^Type {
	prog := c.prog
	if n.op == .QuestionQuestion {
		lt := expr(c, n.a, nil)
		if c.failed do return prog.t_void
		if !is_ref_type(lt) {
			c_error(c, n.line, "'??' requires a nullable reference on the left, got '%s'", type_name(lt))
			return prog.t_void
		}
		emit(c, .Dup, 1)
		emit(c, .Push_Nil)
		emit(c, .Ne_Ref)
		jkeep := emit(c, .Jmp_True)
		emit(c, .Pop)
		res_t: ^Type
		if lt.kind == .Null {
			res_t = expr(c, n.b, nil)
		} else {
			expr_to(c, n.b, lt)
			res_t = lt
		}
		patch(c, jkeep, here(c))
		return res_t
	}
	if n.op == .AndAnd || n.op == .OrOr {
		expr_to(c, n.a, prog.t_bool)
		j := emit(c, Op.Jmp_False if n.op == .AndAnd else Op.Jmp_True)
		expr_to(c, n.b, prog.t_bool)
		jend := emit(c, .Jmp)
		patch(c, j, here(c))
		emit(c, .Const_Val, const_value(c, val_bool(n.op == .OrOr)))
		patch(c, jend, here(c))
		return prog.t_bool
	}

	lhs_start := here(c)
	lt := expr(c, n.a, nil)
	// context for the right side: `state == .Idle`, `r == 'a'`, `r + 1`, `u16_v + 1`, `f32_v * 0.5`
	rt_want: ^Type
	if lt.kind == .Enum || lt.kind == .Rune || (lt.kind == .Int && n.b.kind == .Char_Lit) {
		rt_want = lt
	} else if (lt.kind == .Int || lt.kind == .Float) && (is_int_lit_node(n.b) || is_float_lit_node(n.b)) && n.op != .Shl && n.op != .Shr {
		rt_want = lt
	}
	rt := expr(c, n.b, rt_want)
	if c.failed do return prog.t_void
	// a literal on the left adapts too (`1 + u16_v`, `0.5 * f32_v`, `'a' == x`)
	if lt.kind == .Rune && rt.kind == .Int && n.a.kind == .Char_Lit do lt = rt
	if lt.kind == .Int && rt.kind == .Rune && n.a.kind == .Int_Lit do lt = rt
	if lt != rt && n.op != .Shl && n.op != .Shr {
		if is_int_lit_node(n.a) && (rt.kind == .Int || rt.kind == .Float) && lhs_start < len(c.fn.code) && c.fn.code[lhs_start].op == .Const_Val {
			lit := n.a.a if n.a.kind == .Unary else n.a
			neg := n.a.kind == .Unary
			saved_len := len(c.fn.code)
			adapted := emit_int_lit_as(c, lit, rt, neg)
			if c.failed do return prog.t_void
			if len(c.fn.code) == saved_len + 1 {
				c.fn.code[lhs_start] = c.fn.code[saved_len]
				truncate(c, saved_len)
				lt = adapted
			}
		} else if is_float_lit_node(n.a) && rt == prog.t_f32 && lhs_start < len(c.fn.code) && c.fn.code[lhs_start].op == .Const_Val {
			fv := -n.a.a.fval if n.a.kind == .Unary else n.a.fval
			c.prog.consts[c.fn.code[lhs_start].a] = val_float(f64(f32(fv)))
			lt = prog.t_f32
		}
	}

	// Reference identity: classes, interfaces and null.
	if (n.op == .EqEq || n.op == .NotEq) && is_ref_type(lt) && is_ref_type(rt) {
		compatible := lt == rt || lt.kind == .Null || rt.kind == .Null ||
			lt.kind == .Interface || rt.kind == .Interface
		if !compatible {
			c_error(c, n.line, "cannot compare '%s' with '%s'", type_name(lt), type_name(rt))
			return prog.t_void
		}
		emit(c, Op.Eq_Ref if n.op == .EqEq else Op.Ne_Ref)
		return prog.t_bool
	}
	// Value struct or fixed array compared with interface/Any, or null check error.
	if (n.op == .EqEq || n.op == .NotEq) && (is_value_agg(lt) || is_value_agg(rt)) {
		if lt.kind == .Null || rt.kind == .Null {
			st := lt if is_value_agg(lt) else rt
			c_error(c, n.line, "'%s' cannot be null", type_name(st))
			return prog.t_void
		}
		if (is_value_agg(lt) && rt.kind == .Interface) || (is_value_agg(rt) && lt.kind == .Interface) {
			emit(c, Op.Eq_Val if n.op == .EqEq else Op.Ne_Val)
			return prog.t_bool
		}
	}

	// Bit shifts allow any integer type on the right-hand side.
	if (n.op == .Shl || n.op == .Shr) && lt.kind == .Int && rt.kind == .Int {
		if n.op == .Shl {
			emit(c, .Shl_I)
		} else {
			emit(c, Op.Shr_U if is_unsigned_scalar(lt.scalar) else Op.Shr_I)
		}
		if is_narrow_scalar(lt.scalar) do emit(c, .Narrow, int(lt.scalar))
		return lt
	}

	if lt == prog.t_int && rt == prog.t_float {
		emit(c, .I2F, 1)
		lt = prog.t_float
	} else if lt == prog.t_float && rt == prog.t_int {
		emit(c, .I2F, 0)
		rt = prog.t_float
	}
	if lt != rt {
		c_error(c, n.line, "mismatched operand types '%s' and '%s'", type_name(lt), type_name(rt))
		return prog.t_void
	}
	k := lt.kind
	uns := is_unsigned_scalar(lt.scalar)
	narrow := is_narrow_scalar(lt.scalar)
	#partial switch n.op {
	case .Plus:
		#partial switch k {
		case .Int, .Rune:
			emit(c, .Add_I)
			if narrow do emit(c, .Narrow, int(lt.scalar))
			return lt
		case .Float:
			emit(c, .Add_F)
			if narrow do emit(c, .Narrow, int(lt.scalar))
			return lt
		case .String, .Binary: emit(c, .Concat); return lt
		}
	case .Minus:
		if k == .Int || k == .Rune {
			emit(c, .Sub_I)
			if narrow do emit(c, .Narrow, int(lt.scalar))
			return lt
		}
		if k == .Float {
			emit(c, .Sub_F)
			if narrow do emit(c, .Narrow, int(lt.scalar))
			return lt
		}
	case .Star:
		if k == .Int {
			emit(c, .Mul_I)
			if narrow do emit(c, .Narrow, int(lt.scalar))
			return lt
		}
		if k == .Float {
			emit(c, .Mul_F)
			if narrow do emit(c, .Narrow, int(lt.scalar))
			return lt
		}
	case .Slash:
		if k == .Int {
			emit(c, Op.Div_U if uns else Op.Div_I)
			if narrow do emit(c, .Narrow, int(lt.scalar))
			return lt
		}
		if k == .Float {
			emit(c, .Div_F)
			if narrow do emit(c, .Narrow, int(lt.scalar))
			return lt
		}
	case .Percent:
		if k == .Int {
			emit(c, Op.Mod_U if uns else Op.Mod_I)
			if narrow do emit(c, .Narrow, int(lt.scalar))
			return lt
		}
		if k == .Float {
			emit(c, .Mod_F)
			if narrow do emit(c, .Narrow, int(lt.scalar))
			return lt
		}
	case .Amp:   if k == .Int { emit(c, .And_I); if narrow do emit(c, .Narrow, int(lt.scalar)); return lt }
	case .Pipe:  if k == .Int { emit(c, .Or_I);  if narrow do emit(c, .Narrow, int(lt.scalar)); return lt }
	case .Caret: if k == .Int { emit(c, .Xor_I); if narrow do emit(c, .Narrow, int(lt.scalar)); return lt }
	case .Shl:   if k == .Int { emit(c, .Shl_I); if narrow do emit(c, .Narrow, int(lt.scalar)); return lt }
	case .Shr:   if k == .Int { emit(c, Op.Shr_U if uns else Op.Shr_I); if narrow do emit(c, .Narrow, int(lt.scalar)); return lt }
	case .EqEq, .NotEq, .Lt, .LtEq, .Gt, .GtEq:
		ci := 0
		#partial switch n.op {
		case .EqEq:  ci = 0
		case .NotEq: ci = 1
		case .Lt:    ci = 2
		case .LtEq:  ci = 3
		case .Gt:    ci = 4
		case .GtEq:  ci = 5
		}
		#partial switch k {
		case .Int, .Enum, .Rune:
			ops := [6]Op{.Eq_I, .Ne_I, .Lt_U, .Le_U, .Gt_U, .Ge_U} if uns else [6]Op{.Eq_I, .Ne_I, .Lt_I, .Le_I, .Gt_I, .Ge_I}
			emit(c, ops[ci])
			return prog.t_bool
		case .Float:
			ops := [6]Op{.Eq_F, .Ne_F, .Lt_F, .Le_F, .Gt_F, .Ge_F}
			emit(c, ops[ci])
			return prog.t_bool
		case .String, .Binary:
			emit(c, .Cmp_S, ci)
			return prog.t_bool
		case .Bool:
			if ci == 0 { emit(c, .Eq_B); return prog.t_bool }
			if ci == 1 { emit(c, .Ne_B); return prog.t_bool }
		case .Struct:
			if lt.is_value && (ci == 0 || ci == 1) {
				emit(c, Op.Eq_Val if ci == 0 else Op.Ne_Val)
				return prog.t_bool
			}
		case .Fixed_Array:
			if ci == 0 || ci == 1 {
				emit(c, Op.Eq_Val if ci == 0 else Op.Ne_Val)
				return prog.t_bool
			}
		}
	}
	c_error(c, n.line, "operator not defined for '%s'", type_name(lt))
	return prog.t_void
}

@(private)
is_in_type_params :: proc(name: string, tparams: []string) -> bool {
	for tp in tparams {
		if tp == name do return true
	}
	return false
}

// A function type as Ret(Params), where it is written as Compare<T> or Mapper<T, U>.apply.
@(private)
fn_texpr :: proc(c: ^Compiler, te: ^Type_Expr) -> ^Type_Expr {
	if te == nil || len(te.dims) > 0 do return nil
	if te.is_fn do return te
	args := make(map[string]^Type_Expr, len(te.type_args), context.temp_allocator)
	if td, is_sig := c.generic_sigs[te.name]; is_sig {
		if len(te.type_args) != len(td.type_params) do return nil
		for tp, i in td.type_params do args[tp] = te.type_args[i]
		out, ok := subst_texpr(td.texpr, args)
		return out if ok else nil
	}
	id, is_gen := c.generic_ifaces[te.name]
	if te.member == "" || !is_gen || len(te.type_args) != len(id.type_params) do return nil
	for tp, i in id.type_params do args[tp] = te.type_args[i]
	for fd in id.methods {
		if fd.name != te.member do continue
		ft := new(Type_Expr, context.temp_allocator)
		ft.is_fn = true
		ft.has_this = true
		ft.line = te.line
		this := new(Type_Expr, context.temp_allocator)
		this^ = te^
		this.member = ""
		ft.params = make([dynamic]^Type_Expr, context.temp_allocator)
		append(&ft.params, this)
		for p in fd.params {
			pt, ok := subst_texpr(p.texpr, args)
			if !ok do return nil
			append(&ft.params, pt)
		}
		ok: bool
		ft.ret, ok = subst_texpr(fd.ret, args)
		return ft if ok else nil
	}
	return nil
}

@(private)
subst_texpr :: proc(te: ^Type_Expr, args: map[string]^Type_Expr) -> (out: ^Type_Expr, ok: bool) {
	if te == nil do return nil, true
	out = new(Type_Expr, context.temp_allocator)
	if to, is_arg := args[te.name]; is_arg && !te.is_fn && te.key == nil {
		out^ = to^
		out.result = to.result || te.result
		if len(te.dims) == 0 do return out, true
		if to.key != nil || to.member != "" do return nil, false
		out.dims = make([dynamic]int, context.temp_allocator)
		append(&out.dims, ..to.dims[:])
		append(&out.dims, ..te.dims[:])
		return out, true
	}
	out^ = te^
	out.key = subst_texpr(te.key, args) or_return
	out.val = subst_texpr(te.val, args) or_return
	out.ret = subst_texpr(te.ret, args) or_return
	out.params = make([dynamic]^Type_Expr, context.temp_allocator)
	for p in te.params do append(&out.params, subst_texpr(p, args) or_return)
	out.type_args = make([dynamic]^Type_Expr, context.temp_allocator)
	for a in te.type_args do append(&out.type_args, subst_texpr(a, args) or_return)
	return out, true
}

// An argument without types (x => x * 2) for a parameter that is still waiting for
// some of the generic function's own: the other arguments decide what the lambda
// takes, and its body what it gives.
@(private)
compile_generic_lambda :: proc(c: ^Compiler, n: ^Node, i: int, fd: ^Func_Decl, inferred: ^map[string]^Type, bound: ^map[string]bool) -> ^Type {
	prog := c.prog
	arg := n.list[i]
	ft := fn_texpr(c, fd.params[i].texpr)
	if ft == nil do return compile_lambda(c, arg, nil)
	if len(arg.fdecl.params) != len(ft.params) {
		c_error(c, arg.line, "this lambda has %d parameter(s), and '%s' of %s has %d", len(arg.fdecl.params), fd.params[i].name, fd.name, len(ft.params))
		return prog.t_void
	}
	tparams := fd.type_params[:]
	for p in ft.params {
		if texpr_fully_bound(p, tparams, bound) do continue
		for j in i + 1 ..< len(n.list) {
			later := n.list[j]
			if later.kind == .Lambda && later.fdecl.untyped || texpr_fully_bound(fd.params[j].texpr, tparams, bound) do continue
			// Only for its type: it is compiled again when it is its turn.
			start := here(c)
			got := expr(c, later, nil)
			truncate(c, start)
			if c.failed do return prog.t_void
			unify_type_expr(c, fd.params[j].texpr, got, inferred, bound, tparams, later.line)
			if c.failed do return prog.t_void
		}
		break
	}
	params := make([]^Type, len(ft.params), context.temp_allocator)
	ret: ^Type
	{
		saved_env, saved_mod, saved_file := c.type_env, c.mod, c.file
		c.type_env = inferred^
		c.mod = fd.module
		c.file = fd.file
		defer {
			c.type_env = saved_env
			c.mod = saved_mod
			c.file = saved_file
		}
		for p, k in ft.params {
			if texpr_fully_bound(p, tparams, bound) do params[k] = resolve_type(c, p)
		}
		if texpr_fully_bound(ft.ret, tparams, bound) do ret = resolve_type(c, ft.ret, true)
	}
	if c.failed do return prog.t_void
	for p, k in params {
		if p != nil do continue
		c_error(c, arg.line, "the other arguments of %s don't say what '%s' is: write the types of the lambda, as in int(int a, int b) => a + b",
			fd.name, arg.fdecl.params[k].name)
		return prog.t_void
	}
	got := compile_lambda_as(c, arg, params, ret)
	if c.failed do return prog.t_void
	got = func_type_of(prog, params, got.ret, ft.has_this)
	unify_type_expr(c, ft, got, inferred, bound, tparams, arg.line)
	return got
}

@(private)
texpr_fully_bound :: proc(te: ^Type_Expr, tparams: []string, bound: ^map[string]bool) -> bool {
	if te == nil do return true
	if te.is_fn {
		for p in te.params {
			if !texpr_fully_bound(p, tparams, bound) do return false
		}
		return texpr_fully_bound(te.ret, tparams, bound)
	}
	if te.key != nil {
		return texpr_fully_bound(te.key, tparams, bound) && texpr_fully_bound(te.val, tparams, bound)
	}
	if len(te.type_args) > 0 {
		for ta in te.type_args {
			if !texpr_fully_bound(ta, tparams, bound) do return false
		}
		return true
	}
	if is_in_type_params(te.name, tparams) {
		return bound^[te.name]
	}
	return true
}

@(private)
unify_type_expr :: proc(c: ^Compiler, te: ^Type_Expr, got: ^Type, inferred: ^map[string]^Type, bound: ^map[string]bool, tparams: []string, line: int) {
	if te == nil || got == nil || c.failed do return
	te := te
	if len(te.type_args) > 0 && got.kind == .Func {
		if ft := fn_texpr(c, te); ft != nil do te = ft
	}
	g := got
	if te.result {
		if g.kind != .Result do return
		g = g.elem
	}
	if len(te.dims) > 0 {
		for i := len(te.dims) - 1; i >= 0; i -= 1 {
			d := te.dims[i]
			if d < 0 {
				if g.kind != .Slice do return
				g = g.elem
			} else {
				if g.kind != .Fixed_Array || g.array_len != d do return
				g = g.elem
			}
		}
	}
	if te.is_fn {
		if g.kind != .Func || len(g.params) != len(te.params) do return
		for p, i in te.params {
			unify_type_expr(c, p, g.params[i], inferred, bound, tparams, line)
		}
		if te.ret != nil {
			unify_type_expr(c, te.ret, g.ret, inferred, bound, tparams, line)
		}
		return
	}
	if te.key != nil {
		if g.kind != .Map do return
		unify_type_expr(c, te.key, g.key, inferred, bound, tparams, line)
		unify_type_expr(c, te.val, g.elem, inferred, bound, tparams, line)
		return
	}
	if len(te.type_args) > 0 {
		if sd, is_gen := c.generic_structs[te.name]; is_gen {
			if g.origin_decl == sd && len(g.origin_args) == len(te.type_args) {
				for ta, i in te.type_args {
					unify_type_expr(c, ta, g.origin_args[i], inferred, bound, tparams, line)
				}
			}
			return
		}
		if id, is_gen_i := c.generic_ifaces[te.name]; is_gen_i {
			if g.origin_iface == id && len(g.origin_args) == len(te.type_args) {
				for ta, i in te.type_args {
					unify_type_expr(c, ta, g.origin_args[i], inferred, bound, tparams, line)
				}
			}
			return
		}
		if len(te.type_args) == 1 && g.kind == .Table {
			unify_type_expr(c, te.type_args[0], g.elem, inferred, bound, tparams, line)
		}
		return
	}
	if is_in_type_params(te.name, tparams) {
		if !bound^[te.name] {
			if g.kind == .Void || g.kind == .Null {
				c_error(c, line, "cannot infer type parameter '%s' from '%s' (specify explicit type arguments)", te.name, type_name(g))
				return
			}
			inferred^[te.name] = g
			bound^[te.name] = true
		} else if inferred^[te.name] != g {
			c_error(c, line, "conflicting types inferred for '%s': '%s' vs '%s'", te.name, type_name(inferred^[te.name]), type_name(g))
		}
	}
}

@(private)
compile_generic_call :: proc(c: ^Compiler, n: ^Node, fd: ^Func_Decl, owner: ^Type, base_env: map[string]^Type) -> ^Type {
	prog := c.prog

	// Explicit type arguments: `first<int>(xs)`, `box.map<string>(f)`
	if len(n.type_args) > 0 {
		targs := make([]^Type, len(n.type_args), context.temp_allocator)
		for ta, i in n.type_args do targs[i] = resolve_type(c, ta)
		if c.failed do return prog.t_void
		f := instantiate_func(c, fd, targs, owner, base_env, n.line)
		if c.failed || f == nil do return prog.t_void

		// Build env in case default args need to be compiled
		env := make(map[string]^Type, len(base_env) + len(targs), context.temp_allocator)
		for k, v in base_env do env[k] = v
		for tp, i in fd.type_params do env[tp] = targs[i]

		compile_args(c, n, f.params[:], f.name, f.defaults[:], fd.module, env)
		if owner != nil {
			emit(c, .Call_Method, f.index, len(f.params) + 1)
		} else {
			emit(c, .Call, f.index, len(f.params))
		}
		return f.ret
	}

	// Type argument inference: `first(xs)`, `make_pair("hp", 100)`, `box.map(f)`
	min_args := len(fd.params)
	for min_args > 0 && fd.params[min_args - 1].def_val != nil do min_args -= 1
	if len(n.list) < min_args || len(n.list) > len(fd.params) {
		if min_args == len(fd.params) {
			c_error(c, n.line, "%s expects %d argument(s), got %d", fd.name, len(fd.params), len(n.list))
		} else {
			c_error(c, n.line, "%s expects %d..%d argument(s), got %d", fd.name, min_args, len(fd.params), len(n.list))
		}
		return prog.t_void
	}

	inferred := make(map[string]^Type, len(base_env) + len(fd.type_params), context.temp_allocator)
	for k, v in base_env do inferred[k] = v
	bound := make(map[string]bool, len(fd.type_params), context.temp_allocator)
	arg_types := make([]^Type, len(n.list), context.temp_allocator)

	for arg, i in n.list {
		pte := fd.params[i].texpr
		if texpr_fully_bound(pte, fd.type_params[:], &bound) {
			saved_env := c.type_env
			saved_mod := c.mod
			saved_file := c.file
			c.type_env = inferred
			c.mod = fd.module
			c.file = fd.file
			want := resolve_type(c, pte)
			c.type_env = saved_env
			c.mod = saved_mod
			c.file = saved_file
			if c.failed do return prog.t_void
			expr_to(c, arg, want)
			arg_types[i] = want
		} else if arg.kind == .Lambda && arg.fdecl.untyped {
			arg_types[i] = compile_generic_lambda(c, n, i, fd, &inferred, &bound)
			if c.failed do return prog.t_void
		} else {
			got := expr(c, arg, nil)
			if c.failed do return prog.t_void
			arg_types[i] = got
			unify_type_expr(c, pte, got, &inferred, &bound, fd.type_params[:], arg.line)
			if c.failed do return prog.t_void
		}
	}

	targs := make([]^Type, len(fd.type_params), context.temp_allocator)
	for tp, i in fd.type_params {
		if !bound[tp] {
			c_error(c, n.line, "cannot infer type parameter '%s' for '%s'; specify explicit type arguments like %s<...>(...)", tp, fd.name, fd.name)
			return prog.t_void
		}
		targs[i] = inferred[tp]
	}

	f := instantiate_func(c, fd, targs, owner, base_env, n.line)
	if c.failed || f == nil do return prog.t_void

	for i in 0 ..< len(n.list) {
		have := arg_types[i]
		want := f.params[i]
		if have == want do continue
		if want.kind == .Table && have == want.key do continue
		if have.kind == .Table && want == have.key do continue
		if func_fits(have, want) do continue
		if want.kind == .Interface && have.kind != .Slice && have.kind != .Enum && have.kind != .Rune && satisfies(have, want) do continue
		c_error(c, n.list[i].line, "cannot use '%s' as '%s'", type_name(have), type_name(want))
		return prog.t_void
	}

	// Evaluate any omitted trailing default arguments under the generic's module & type env.
	if len(n.list) < len(f.params) {
		saved_env := c.type_env
		saved_mod := c.mod
		saved_file := c.file
		c.type_env = inferred
		if fd.module != nil do c.mod = fd.module
		c.file = fd.file
		for i in len(n.list) ..< len(f.params) {
			expr_to(c, f.defaults[i], f.params[i])
		}
		c.line = n.line // of the call, not of the default
		c.type_env = saved_env
		c.mod = saved_mod
		c.file = saved_file
	}

	if owner != nil {
		emit(c, .Call_Method, f.index, len(f.params) + 1)
	} else {
		emit(c, .Call, f.index, len(f.params))
	}
	return f.ret
}

@(private)
compile_args :: proc(c: ^Compiler, n: ^Node, params: []^Type, what: string, defaults: []^Node = nil, def_mod: ^Module = nil, def_env: map[string]^Type = nil) {
	min_args := len(params)
	if len(defaults) == len(params) {
		for min_args > 0 && defaults[min_args - 1] != nil do min_args -= 1
	}
	if len(n.list) < min_args || len(n.list) > len(params) {
		if min_args == len(params) {
			c_error(c, n.line, "%s expects %d argument(s), got %d", what, len(params), len(n.list))
		} else {
			c_error(c, n.line, "%s expects %d..%d argument(s), got %d", what, min_args, len(params), len(n.list))
		}
		return
	}
	for a, i in n.list do expr_to(c, a, params[i])
	if len(n.list) < len(params) {
		saved_mod := c.mod
		saved_env := c.type_env
		if def_mod != nil do c.mod = def_mod
		if def_env != nil do c.type_env = def_env
		for i in len(n.list) ..< len(params) {
			expr_to(c, defaults[i], params[i])
		}
		c.line = n.line // of the call, not of the default
		c.mod = saved_mod
		c.type_env = saved_env
	}
}

@(private)
compile_call :: proc(c: ^Compiler, n: ^Node) -> ^Type {
	prog := c.prog
	callee := n.a

	if callee.kind == .Type_Ref {
		to := resolve_type(c, callee.texpr)
		if len(n.list) != 1 {
			c_error(c, n.line, "conversion to '%s' takes exactly one argument", type_name(to))
			return prog.t_void
		}
		return compile_cast(c, to, n.list[0])
	}

	// Color.from_name("Red"), Color.from_value(2)
	if callee.kind == .Member && (callee.name == "from_name" || callee.name == "from_value") {
		if et := enum_type_named(c, callee.a); et != nil {
			fd := c.generic_funcs["__enum_from_name" if callee.name == "from_name" else "__enum_from_value"]
			f := instantiate_func(c, fd, {et}, nil, nil, n.line)
			if c.failed || f == nil do return prog.t_void
			compile_args(c, n, f.params[:], callee.name)
			emit(c, .Call, f.index, len(f.params))
			return f.ret
		}
	}

	if callee.kind == .Ident {
		name := callee.name
		if name == BUCKET do return compile_bucket(c, n)

		// a local (or captured) variable holding a function
		if l, ok := lookup(c, name); ok {
			emit(c, .Load_Local, l.slot)
			return compile_value_call(c, n, l.type)
		}
		if c.is_lambda && !hides_outer(c.this_type, c.this_slot, name) {
			if i, t := capture_at(c, len(c.outer), name); i >= 0 {
				emit_capture(c, i)
				return compile_value_call(c, n, t)
			}
		}

		switch name {
		case "print":
			for a in n.list {
				t := expr(c, a, nil)
				if t.kind == .Void do c_error(c, a.line, "cannot print a void value")
				if t.kind == .Enum do emit(c, .Enum_Str, t.index)
				if t.kind == .Rune do emit(c, .Rune_Str)
			}
			emit(c, .Print, len(n.list))
			return prog.t_void
		case "format":
			if len(n.list) < 1 {
				c_error(c, n.line, "format() expects a format string and optional values")
				return prog.t_string
			}
			expr_to(c, n.list[0], prog.t_string)
			for a in n.list[1:] {
				t := expr(c, a, nil)
				if t.kind == .Void do c_error(c, a.line, "cannot format a void value")
				if t.kind == .Enum do emit(c, .Enum_Str, t.index)
				if t.kind == .Rune do emit(c, .Rune_Str)
			}
			emit(c, .Format, len(n.list))
			return prog.t_string
		case "assert":
			if len(n.list) != 1 && len(n.list) != 2 {
				c_error(c, n.line, "assert() takes a bool condition and an optional message")
				return prog.t_void
			}
			expr_to(c, n.list[0], prog.t_bool)
			if len(n.list) == 2 {
				expr_to(c, n.list[1], prog.t_string)
			}
			emit(c, .Assert, 1 if len(n.list) == 2 else 0)
			return prog.t_void
		case "sort":
			if len(n.list) != 1 && len(n.list) != 2 {
				c_error(c, n.line, "sort() takes a slice, or a slice and a comparator bool(T, T)")
				return prog.t_void
			}
			st := expr(c, n.list[0], nil)
			if c.failed do return prog.t_void
			if st.kind != .Slice {
				c_error(c, n.list[0].line, "sort() requires a slice, got '%s'", type_name(st))
				return prog.t_void
			}
			if len(n.list) == 1 {
				#partial switch st.elem.kind {
				case .Int, .Float, .Bool, .String, .Enum, .Rune, .Binary:
				case:
					c_error(c, n.line, "sort() on '%s' needs a comparator: sort(xs, (a, b) => a.x < b.x)", type_name(st))
					return prog.t_void
				}
				emit(c, .Slice_Sort, 0)
			} else {
				want_cmp := func_type_of(prog, []^Type{st.elem, st.elem}, prog.t_bool)
				expr_to(c, n.list[1], want_cmp)
				emit(c, .Slice_Sort, 1)
			}
			return prog.t_void
		case "clone":
			if len(n.list) != 1 {
				c_error(c, n.line, "clone() takes exactly one argument")
				return prog.t_void
			}
			t := expr(c, n.list[0], nil)
			if t.kind == .Void || t.kind == .Null {
				c_error(c, n.line, "cannot clone '%s'", type_name(t))
			}
			emit(c, .Clone)
			return t
		case "sizeof":
			if len(n.list) != 1 {
				c_error(c, n.line, "sizeof() takes one type name or value")
				return prog.t_void
			}
			t := type_named(c, n.list[0])
			if t == nil {
				t = expr(c, n.list[0], nil)
				if c.failed do return prog.t_void
				if t.kind != .Void do emit(c, .Pop)
			}
			if !is_pod_type(t) {
				c_error(c, n.line, "sizeof() requires a scalar or POD struct type, got '%s'", type_name(t))
				return prog.t_void
			}
			emit_int(c, i64(t.byte_size))
			return prog.t_int
		case "type_of":
			if len(n.list) != 1 {
				c_error(c, n.line, "type_of() takes one value or type name")
				return prog.t_void
			}
			// A type name, or the static type: exact, also for enums and runes.
			// Only an interface has to be asked at runtime.
			t := type_named(c, n.list[0])
			if t == nil {
				t = expr(c, n.list[0], nil)
				if c.failed do return prog.t_void
				if t.kind == .Interface {
					emit(c, .Type_Of)
					return prog.t_type
				}
				if t.kind != .Void do emit(c, .Pop)
			}
			if t.kind == .Void || t.kind == .Null {
				c_error(c, n.line, "'%s' has no Type", type_name(t))
				return prog.t_void
			}
			emit(c, .Const, const_value(c, val_type(t)))
			return prog.t_type
		case "error":
			// error([kind,] message [, instigator]). Without a kind it has
			// the instigator's.
			if len(n.list) < 1 || len(n.list) > 3 {
				c_error(c, n.line, "error() takes a message, with a kind before it and the error that led to it after it if you like")
				return prog.t_void
			}
			rest := n.list[:]
			if len(rest) == 1 {
				emit_int(c, 0)
			} else {
				t_kind := prog.t_error.fields[0].type
				first := expr(c, rest[0], t_kind)
				if c.failed do return prog.t_void
				if first == prog.t_string && len(rest) == 2 {
					expr_to(c, rest[1], prog.t_error)
					emit(c, .Call, prog.func_by_name["__error_from"].index, 2)
					return prog.t_error
				}
				coerce(c, first, t_kind, rest[0].line)
				rest = rest[1:]
			}
			expr_to(c, rest[0], prog.t_string)
			if len(rest) == 2 {
				expr_to(c, rest[1], prog.t_error)
			} else {
				emit(c, .Push_Nil)
			}
			emit(c, .Make_Struct, prog.t_error.index)
			return prog.t_error
		case "collect":
			if len(n.list) != 0 {
				c_error(c, n.line, "collect() takes no arguments")
				return prog.t_void
			}
			emit(c, .Collect)
			return prog.t_int
		}

		if to, is_type := find_type(c, name); is_type {
			if len(n.list) != 1 {
				c_error(c, n.line, "conversion to '%s' takes exactly one argument", name)
				return prog.t_void
			}
			return compile_cast(c, to, n.list[0])
		}

		if c.this_type != nil {
			if gfd := find_generic_method(c.this_type, name); gfd != nil {
				emit_this(c, callee.line)
				return compile_generic_call(c, n, gfd, c.this_type, c.this_type.type_env)
			}
			if m := find_method(c.this_type, name); m != nil {
				if len(n.type_args) > 0 {
					c_error(c, n.line, "method '%s' is not generic", name)
					return prog.t_void
				}
				emit_this(c, callee.line)
				if c.this_type.kind == .Interface {
					compile_args(c, n, m.params, name, m.defaults, m.module, c.this_type.type_env)
					emit(c, .Call_Iface, program_name_index(prog, name), len(m.params) + 1)
					return m.ret
				}
				compile_args(c, n, m.params, name, m.defaults, m.func.decl.module if m.func != nil && m.func.decl != nil else nil, c.this_type.type_env)
				emit(c, .Call_Method, m.func.index, len(m.params) + 1)
				return m.ret
			}
			if fi := field_index(c.this_type, name); fi >= 0 && c.this_type.fields[fi].type.kind == .Func {
				emit_this(c, callee.line)
				if c.this_type.kind == .Interface do return compile_iface_field_call(c, n, c.this_type, fi)
				return compile_field_call(c, n, c.this_type, fi)
			}
		}

		if gfd, ok := find_generic_func(c, name); ok {
			return compile_generic_call(c, n, gfd, nil, nil)
		}
		if f, ok := find_func(c, name); ok {
			if len(n.type_args) > 0 {
				c_error(c, n.line, "function '%s' is not generic", name)
				return prog.t_void
			}
			compile_args(c, n, f.params[:], name, f.defaults[:], f.decl.module if f.decl != nil else nil)
			emit(c, .Call, f.index, len(f.params))
			return f.ret
		}
		if g, ok := find_global(c, name); ok {
			emit(c, .Load_Global, g)
			return compile_value_call(c, n, prog.globals[g].type)
		}
		c_error(c, n.line, "unknown function '%s'", name)
		return prog.t_void
	}

	if callee.kind == .Member {
		name := callee.name

		// module.function(args...)
		if key, is_mod := module_key(c, callee.a); is_mod {
			full := fmt.aprintf("%s.%s", key, name)
			if gfd, ok := c.generic_funcs[full]; ok {
				return compile_generic_call(c, n, gfd, nil, nil)
			}
			if f, ok := prog.func_by_name[full]; ok {
				if len(n.type_args) > 0 {
					c_error(c, n.line, "function '%s' is not generic", full)
					return prog.t_void
				}
				compile_args(c, n, f.params[:], full, f.defaults[:], f.decl.module if f.decl != nil else nil)
				emit(c, .Call, f.index, len(f.params))
				return infer_table_ret(c, n, f.ret, nil)
			}
			if g, ok := prog.global_by_name[full]; ok {
				emit(c, .Load_Global, g)
				return compile_value_call(c, n, prog.globals[g].type)
			}
			if to, ok := prog.type_by_name[full]; ok {
				if len(n.list) != 1 {
					c_error(c, n.line, "conversion to '%s' takes exactly one argument", full)
					return prog.t_void
				}
				return compile_cast(c, to, n.list[0])
			}
			c_error(c, n.line, "module '%s' has no function '%s'", callee.a.name, name)
			return prog.t_void
		}

		// Type.method(receiver, args...)
		if st := struct_type_named(c, callee.a); st != nil {
			m := find_method(st, name)
			if m == nil {
				c_error(c, n.line, "'%s' has no method '%s'", st.name, name)
				return prog.t_void
			}
			ft := unbound_method_type(c, st, m)
			compile_args(c, n, ft.params, name)
			emit(c, .Call, m.func.index, len(ft.params))
			return m.ret
		}

		start := here(c)
		bt := expr(c, callee.a, nil) // the receiver, passed first
		if c.failed do return prog.t_void

		#partial switch bt.kind {
		case .Slice:
			truncate(c, start)
			return compile_slice_method(c, n, bt)
		case .Map:
			return compile_map_method(c, n, bt)
		case .Queue:
			return compile_queue_method(c, n)
		case .Type:
			if f, ok := prog.func_by_name[fmt.tprintf("__type_%s", name)]; ok && (len(f.params) > 1 || name == "create") {
				compile_args(c, n, f.params[1:], name)
				emit(c, .Call, f.index, len(f.params))
				return f.ret
			}
		case .Struct, .Table:
			row_t := bt.elem if bt.kind == .Table else nil
			st := bt.key if bt.kind == .Table else bt
			if gfd := find_generic_method(st, name); gfd != nil {
				return compile_generic_call(c, n, gfd, st, st.type_env)
			}
			if m := find_method(st, name); m != nil {
				if len(n.type_args) > 0 {
					c_error(c, n.line, "method '%s' is not generic", name)
					return prog.t_void
				}
				compile_args(c, n, m.params, name, m.defaults, m.func.decl.module if m.func != nil && m.func.decl != nil else nil, st.type_env)
				emit(c, .Call_Method, m.func.index, len(m.params) + 1)
				return infer_table_ret(c, n, m.ret, row_t)
			}
			if fi := field_index(st, name); fi >= 0 && st.fields[fi].type.kind == .Func {
				return compile_field_call(c, n, st, fi)
			}
		case .Interface:
			if m := find_method(bt, name); m != nil {
				compile_args(c, n, m.params, name, m.defaults, m.module, bt.type_env)
				emit(c, .Call_Iface, program_name_index(prog, name), len(m.params) + 1)
				return m.ret
			}
			if fi := field_index(bt, name); fi >= 0 && bt.fields[fi].type.kind == .Func {
				return compile_iface_field_call(c, n, bt, fi)
			}
		}
		c_error(c, n.line, "'%s' has no method '%s'", type_name(bt), name)
		return prog.t_void
	}

	// any other expression that gives a function: handlers[i](x), make_adder(2)(3)
	t := expr(c, callee, nil)
	if c.failed do return prog.t_void
	return compile_value_call(c, n, t)
}

// The function value is on the stack; push the arguments and call it.
@(private)
compile_value_call :: proc(c: ^Compiler, n: ^Node, ft: ^Type) -> ^Type {
	if ft.kind != .Func {
		c_error(c, n.line, "'%s' is not a function", type_name(ft))
		return c.prog.t_void
	}
	compile_args(c, n, ft.params, "this function")
	emit(c, .Call_Value, 0, len(ft.params))
	return ft.ret
}

// obj.field(args) where the field holds a function. The struct is on the
// stack. It is passed if the function has a `this`, or takes the struct as its
// first parameter and one argument is left out (fn_field_mode .Self).
@(private)
compile_field_call :: proc(c: ^Compiler, n: ^Node, st: ^Type, fi: int) -> ^Type {
	f := st.fields[fi]
	ft := f.type
	if ft.has_this {
		if !check_field_this(c, n, st, f) do return c.prog.t_void
		compile_args(c, n, ft.params[1:], f.name)
		emit(c, .Call_Field, fi, len(n.list) | (1 << 16))
		return ft.ret
	}
	if len(n.list) == len(ft.params) {
		compile_args(c, n, ft.params, f.name)
		emit(c, .Call_Field, fi, len(ft.params))
		return ft.ret
	}
	if len(n.list) + 1 == len(ft.params) && type_sig_equal(ft.params[0], st) {
		compile_args(c, n, ft.params[1:], f.name)
		emit(c, .Call_Field, fi, len(n.list) | (1 << 16))
		return ft.ret
	}
	c_error(c, n.line, "%s expects %d argument(s), got %d", f.name, len(ft.params), len(n.list))
	return c.prog.t_void
}

// The same with an interface on the stack.
@(private)
compile_iface_field_call :: proc(c: ^Compiler, n: ^Node, it: ^Type, fi: int) -> ^Type {
	f := it.fields[fi]
	field := program_name_index(c.prog, f.name)
	if !f.type.has_this {
		emit(c, .Iface_Field, field)
		return compile_value_call(c, n, f.type)
	}
	if !check_field_this(c, n, it, f) do return c.prog.t_void
	obj := alloc_slot(c, false, it)
	emit(c, .Store_Local, obj)
	emit(c, .Load_Local, obj)
	emit(c, .Iface_Field, field)
	emit(c, .Load_Local, obj)
	compile_args(c, n, f.type.params[1:], f.name)
	emit(c, .Call_Value, 0, len(f.type.params))
	return f.type.ret
}

@(private)
check_field_this :: proc(c: ^Compiler, n: ^Node, t: ^Type, f: Field) -> bool {
	if this_fits(t, f.type.params[0]) do return true
	c_error(c, n.line, "'%s' of '%s' takes a '%s' as 'this'%s", f.name, type_name(t), type_name(f.type.params[0]),
		missing_member(t, f.type.params[0]) if f.type.params[0].kind == .Interface else "")
	return false
}

// `Player` in `Player.update`, unless the name is shadowed by a variable.
@(private)
struct_type_named :: proc(c: ^Compiler, n: ^Node) -> ^Type {
	t := type_named(c, n)
	if t == nil || t.kind != .Struct do return nil
	return t
}

// ret(Owner this, params...)
@(private)
unbound_method_type :: proc(c: ^Compiler, owner: ^Type, m: ^Method) -> ^Type {
	params := make([]^Type, len(m.params) + 1, context.temp_allocator)
	params[0] = owner
	copy(params[1:], m.params)
	return func_type_of(c.prog, params, m.ret, true)
}

// Pushes the receiver: the `this` slot in a method, or a capture of it in a lambda.
@(private)
emit_this :: proc(c: ^Compiler, line: int) {
	if c.this_slot >= 0 {
		emit(c, Op.Load_Local_Val if is_prim_val(c.this_type) else Op.Load_Local, c.this_slot)
		return
	}
	if c.is_lambda {
		if i, _ := capture_at(c, len(c.outer), "this"); i >= 0 {
			emit_capture(c, i)
			return
		}
	}
	c_error(c, line, "'this' is not available here")
}

// In a lambda with its own `this` (or any method), do the members of that hide
// what `name` is outside of the lambda?
@(private)
hides_outer :: proc(this_type: ^Type, this_slot: int, name: string) -> bool {
	if this_type == nil || this_slot < 0 do return false
	return field_index(this_type, name) >= 0 || find_method(this_type, name) != nil || find_generic_method(this_type, name) != nil
}

@(private)
lookup_in :: proc(scopes: []Scope, name: string) -> (Local, bool) {
	for i := len(scopes) - 1; i >= 0; i -= 1 {
		if l, ok := scopes[i].names[name]; ok do return l, true
	}
	return {}, false
}

// Finds or adds a capture of `name` for the function at `level`
// (len(c.outer) is the function being compiled; lower levels enclose it).
// A lambda inside a lambda captures through its parent, which then captures
// from its own parent, and so on. Returns -1 if `name` isn't an enclosing local.
@(private)
capture_at :: proc(c: ^Compiler, level: int, name: string) -> (int, ^Type) {
	caps: ^[dynamic]Capture
	is_lambda: bool
	if level == len(c.outer) {
		caps = &c.captures
		is_lambda = c.is_lambda
	} else {
		caps = &c.outer[level].captures
		is_lambda = c.outer[level].is_lambda
	}
	if !is_lambda || level == 0 do return -1, nil
	for cap, i in caps^ {
		if cap.name == name do return i, cap.type
	}
	parent := &c.outer[level - 1]
	if name == "this" {
		if parent.this_slot >= 0 {
			append(caps, Capture{name = name, type = parent.this_type, from_local = true, slot = parent.this_slot})
			return len(caps^) - 1, parent.this_type
		}
	} else if l, ok := lookup_in(parent.scopes[:], name); ok {
		append(caps, Capture{name = name, type = l.type, from_local = true, slot = l.slot})
		return len(caps^) - 1, l.type
	} else if hides_outer(parent.this_type, parent.this_slot, name) {
		return -1, nil // a member of that lambda's `this`
	}
	if parent.is_lambda {
		if pi, pt := capture_at(c, level - 1, name); pi >= 0 {
			append(caps, Capture{name = name, type = pt, from_local = false, slot = pi})
			return len(caps^) - 1, pt
		}
	}
	return -1, nil
}

// A lambda. One without types takes them from `want`.
@(private)
compile_lambda :: proc(c: ^Compiler, n: ^Node, want: ^Type) -> ^Type {
	prog := c.prog
	fd := n.fdecl
	target := want
	if target != nil && target.kind == .Result do target = target.elem
	if fd.untyped {
		if target == nil {
			c_error(c, n.line, "nothing here says which types this lambda has: write them, as in int(int a, int b) => a + b")
			return prog.t_void
		}
		if target.kind != .Func {
			if target.kind == .Interface {
				c_error(c, n.line, "'%s' doesn't say which types this lambda has: write them, as in int(int a, int b) => a + b", type_name(target))
			} else {
				c_error(c, n.line, "a lambda can't be used as '%s'", type_name(target))
			}
			return prog.t_void
		}
		if len(fd.params) != len(target.params) {
			c_error(c, n.line, "this lambda has %d parameter(s), and '%s' has %d", len(fd.params), type_name(target), len(target.params))
			return prog.t_void
		}
		compile_lambda_as(c, n, target.params, target.ret)
		return target
	}
	return compile_lambda_as(c, n, nil, nil)
}

// Finds out what a lambda returns from the first value it gives (nil: none).
// Leaves that on the stack.
@(private)
infer_lambda_ret :: proc(c: ^Compiler, value: ^Node) {
	if value == nil {
		c.fn.ret = c.prog.t_void
		return
	}
	c.escape_depth += 1
	t := expr(c, value, nil)
	c.escape_depth -= 1
	if t.kind == .Null do c_error(c, value.line, "null doesn't say what this lambda returns: write its types, as in Node(int id) => null")
	c.fn.ret = t
}

// The body of a lambda that is one expression, or one assignment.
@(private)
compile_lambda_expr :: proc(c: ^Compiler, f: ^Func, body: ^Node) {
	if body.kind != .Expr_Stmt {
		if f.ret == c.t_infer do f.ret = c.prog.t_void
		if f.ret.kind != .Void && !(f.ret.kind == .Result && f.ret.elem.kind == .Void) {
			c_error(c, body.line, "this lambda has to give '%s', and an assignment gives nothing", type_name(f.ret))
		}
		stmt(c, body)
		return
	}
	if f.ret == c.t_infer {
		infer_lambda_ret(c, body.a)
		emit(c, .Ret_Void if f.ret.kind == .Void else .Ret)
		return
	}
	if f.ret.kind == .Void {
		stmt(c, body)
		return
	}
	if f.ret.kind == .Result && f.ret.elem.kind == .Void && body.a.kind != .Else {
		// what it gives is not used, unless that is an error
		t := expr_raw(c, body.a, nil)
		if c.failed do return
		if t.kind == .Result || t == c.prog.t_error {
			coerce(c, t, f.ret, body.line)
			emit(c, .Ret)
		} else if t.kind != .Void {
			emit(c, .Pop)
		}
		return
	}
	if f.ret.kind == .Result && f.ret.elem.kind == .Void {
		stmt(c, body)
		return
	}
	ret := Node{kind = .Return, line = body.line, a = body.a}
	stmt(c, &ret)
}

// Compiles a lambda as its own function right away, so it can see (and capture)
// the enclosing locals declared so far. One without types gets the given ones;
// its ret may be nil: whatever the body gives. Returns its type.
@(private)
compile_lambda_as :: proc(c: ^Compiler, n: ^Node, params: []^Type, ret: ^Type) -> ^Type {
	prog := c.prog
	fd := n.fdecl
	c.lambda_count += 1
	name := fmt.aprintf("%s$lambda%d", c.fn.name, c.lambda_count)
	f: ^Func
	if fd.untyped {
		f = new(Func)
		f.name = name
		f.decl = fd
		if c.t_infer == nil {
			c.t_infer = new(Type)
			c.t_infer.name = "?"
		}
		f.ret = ret if ret != nil else c.t_infer
		for p, i in params {
			append(&f.params, p)
			append(&f.defaults, nil)
			if fd.params[i].name != "this" do continue
			check_this_type(c, p, fd.params[i].line)
			f.has_this = true
		}
		f.index = len(prog.funcs)
		append(&prog.funcs, f)
	} else {
		f = make_func(c, fd, name)
	}
	f.is_lambda = true
	f.file = c.file
	if c.failed do return prog.t_void

	append(&c.outer, Fn_State{
		fn = c.fn, scopes = c.scopes, slot_prim = c.slot_prim, slice_muts = c.slice_muts,
		escape_depth = c.escape_depth, next_slot = c.next_slot, loops = c.loops,
		this_type = c.this_type, this_slot = c.this_slot,
		captures = c.captures, is_lambda = c.is_lambda, line = c.line,
		handlers = c.handlers, in_defer = c.in_defer,
		slot_types = c.slot_types, gen = c.gen, deep_handlers = c.deep_handlers,
	})
	c.slot_types = {}
	c.gen = nil
	c.deep_handlers = 0
	c.handlers = 0
	c.in_defer = 0 // its own returns are fine
	c.fn = f
	c.scopes = {}
	c.slot_prim = {}
	c.slice_muts = {}
	c.escape_depth = 0
	c.loops = {}
	c.captures = {}
	c.next_slot = 0
	c.is_lambda = true
	c.this_slot = -1 // this_type stays: fields and `this` are reached through a capture
	append(&c.scopes, Scope{})
	if fd.yields do gen_begin(c, f)
	declare_params(c, f)
	gen_params_done(c)
	if fd.is_expr do compile_lambda_expr(c, f, fd.body.list[0])
	else do for st in fd.body.list do stmt(c, st)
	if has_any_defers(c) do emit_defers_from(c, 0)
	if f.ret == c.t_infer do f.ret = prog.t_void
	emit_end(c, f)
	check_slice_param_warnings(c)
	gen_end(c)
	f.n_captures = len(c.captures)
	caps := c.captures

	saved := pop(&c.outer)
	c.fn = saved.fn
	c.scopes = saved.scopes
	c.slot_prim = saved.slot_prim
	c.slice_muts = saved.slice_muts
	c.escape_depth = saved.escape_depth
	c.next_slot = saved.next_slot
	c.loops = saved.loops
	c.this_type = saved.this_type
	c.this_slot = saved.this_slot
	c.captures = saved.captures
	c.is_lambda = saved.is_lambda
	c.handlers = saved.handlers
	c.in_defer = saved.in_defer
	c.slot_types = saved.slot_types
	c.gen = saved.gen
	c.deep_handlers = saved.deep_handlers
	c.line = saved.line

	if len(caps) == 0 {
		emit(c, .Const, const_value(c, func_ref(f)))
	} else {
		for cap in caps {
			if cap.from_local do emit(c, .Load_Local, cap.slot)
			else do emit_capture(c, cap.slot)
		}
		emit(c, .Make_Closure, f.index, len(caps))
	}
	return func_type_of(prog, f.params[:], f.ret, f.has_this)
}

// a.push(x), a.pop(), a.clear(), a.remove(i)
// A slice is a (backing, offset, length) view, so these load the header from
// wherever `a` lives, update it, and store the new header back there.
@(private)
compile_slice_method :: proc(c: ^Compiler, n: ^Node, st: ^Type) -> ^Type {
	prog := c.prog
	target := n.a.a
	name := n.a.name

	want_args := 0
	switch name {
	case "push", "remove": want_args = 1
	case "pop", "clear":   want_args = 0
	case:
		c_error(c, n.line, "'%s' has no method '%s' (slices have push, pop, clear and remove)", type_name(st), name)
		return prog.t_void
	}
	if len(n.list) != want_args {
		c_error(c, n.line, "%s() expects %d argument(s), got %d", name, want_args, len(n.list))
		return prog.t_void
	}

	// Variables, fields and elements are updated in place; anything else
	// (a call result, a sub-slice) goes through a hidden local.
	lv: LValue
	temp := -1
	#partial switch target.kind {
	case .Ident, .Member, .Index:
		ok: bool
		lv, ok = lv_prepare(c, target)
		if !ok do return prog.t_void
		if target.kind == .Ident && lv.kind == .Local {
			if l, found := lookup(c, target.name); found && l.is_param {
				already := false
				for m in c.slice_muts {
					if m.slot == l.slot { already = true; break }
				}
				if !already {
					append(&c.slice_muts, Slice_Param_Mut{
						slot = l.slot, name = target.name, method = name, line = n.line,
					})
				}
			}
		}
	case:
		expr(c, target, nil)
		temp = alloc_slot(c)
		emit(c, .Store_Local, temp)
		lv = LValue{.Local, temp, st, nil}
	}

	lv_load(c, lv)
	result := prog.t_void
	switch name {
	case "push":
		expr_to(c, n.list[0], st.elem)
		emit(c, .Slice_Push, st.index)
		lv_store(c, lv)
	case "remove":
		expr_to(c, n.list[0], prog.t_int)
		emit(c, .Slice_Remove, st.index)
		lv_store(c, lv)
	case "clear":
		emit(c, .Slice_Clear)
		lv_store(c, lv)
	case "pop":
		emit(c, .Slice_Pop) // -> header', element
		hold := alloc_slot(c)
		emit(c, .Store_Local, hold)
		lv_store(c, lv)
		emit(c, .Take_Local, hold)
		result = st.elem
	}
	if temp >= 0 do emit(c, .Clear_Local, temp)
	return result
}

@(private)
compile_cast :: proc(c: ^Compiler, to: ^Type, arg: ^Node) -> ^Type {
	prog := c.prog
	from := expr(c, arg, nil)
	if c.failed do return prog.t_void
	if from == to do return to
	// Out of an interface (e.g. a message: int(m), Player(m)): checked at runtime.
	if from.kind == .Interface && to.kind != .Interface && to.kind != .String {
		emit(c, .Cast, to.index)
		if to.kind == .Int || to.kind == .Float do emit(c, .Narrow, int(to.scalar))
		return to
	}
	#partial switch to.kind {
	case .Int:
		#partial switch from.kind {
		case .Int:
			emit(c, .Narrow, int(to.scalar))
			return to
		case .Float:
			emit(c, Op.F2U if is_unsigned_scalar(to.scalar) else Op.F2I)
			if is_narrow_scalar(to.scalar) do emit(c, .Narrow, int(to.scalar))
			return to
		case .Bool:
			emit(c, .B2I)
			if to.scalar != .I64 do emit(c, .Narrow, int(to.scalar))
			return to
		case .Enum, .Rune:
			if to.scalar != .I64 do emit(c, .Narrow, int(to.scalar))
			return to
		}
	case .Enum:
		if from.kind == .Int {
			if is_unsigned_scalar(from.scalar) do emit(c, .Narrow, int(Scalar_Kind.I64))
			return to // unchecked, like C
		}
	case .Rune:
		if from.kind == .Int {
			if is_unsigned_scalar(from.scalar) do emit(c, .Narrow, int(Scalar_Kind.I64))
			return to // a code point; not validated, like Odin
		}
	case .Float:
		if from.kind == .Float {
			if to.scalar == .F32 do emit(c, .Narrow, int(Scalar_Kind.F32))
			return to
		}
		if from.kind == .Int {
			emit(c, Op.U2F if is_unsigned_scalar(from.scalar) else Op.I2F, 0)
			if to.scalar == .F32 do emit(c, .Narrow, int(Scalar_Kind.F32))
			return to
		}
	case .Bool:
		if from.kind == .Int {
			emit_int(c, 0)
			emit(c, .Ne_I)
			return to
		}
	case .String:
		if from.kind == .Enum {
			emit(c, .Enum_Str, from.index)
		} else if from.kind == .Rune {
			emit(c, .Rune_Str) // string('é') is "é"
		} else {
			emit(c, .To_Str)
		}
		return to
	case .Binary:
		if from.kind == .String ||
		   (from.kind == .Slice && (from.elem.kind == .Int || is_packed_slice(from.elem))) ||
		   ((from.kind == .Struct || from.kind == .Fixed_Array) && (from.layout == .Inline || from.layout == .Pod)) {
			emit(c, .To_Bin)
			return to
		}
	case .Struct, .Fixed_Array, .Slice, .Map:
		if from.kind == .Interface { emit(c, .Cast, to.index); return to }
		if from.kind == .Null && to.kind == .Struct && !to.is_value do return to
	case .Interface:
		if satisfies(from, to) {
			emit_boxed(c, from)
			return to
		}
		if from.kind == .Interface { emit(c, .Cast, to.index); return to }
		if from.kind == .Null do return to
	}
	c_error(c, arg.line, "cannot convert '%s' to '%s'", type_name(from), type_name(to))
	return prog.t_void
}

// --- enums, patterns, switch ----------------------------------------------------------------

// `Color` in `Color.Red`, unless the name is shadowed by a variable.
@(private)
enum_type_named :: proc(c: ^Compiler, n: ^Node) -> ^Type {
	t := type_named(c, n)
	if t == nil || t.kind != .Enum do return nil
	return t
}

// Color.values, Color.names, Color.descriptions: new lists, in the order of the enum.
@(private)
compile_enum_list :: proc(c: ^Compiler, et: ^Type, name: string) -> ^Type {
	elem: ^Type
	switch name {
	case "values":
		elem = et
		for v in et.enum_vals do emit_int(c, v)
	case "names", "descriptions":
		elem = c.prog.t_string
		for v in (et.enum_strs if name == "names" else et.enum_texts) do emit(c, .Const, str_const_index(c, str_view(v)))
	case:
		return nil
	}
	st := slice_of(c.prog, elem)
	emit(c, .Make_Array, st.index, len(et.enum_vals))
	return st
}

@(private)
str_const_index :: proc(c: ^Compiler, s: string) -> int {
	idx, ok := c.prog.str_consts[s]
	if !ok {
		idx = const_value(c, make_const_string(s))
		c.prog.str_consts[s] = idx
	}
	return idx
}

// Subject string must already be on the stack. Leaves a bool.
@(private)
emit_glob :: proc(c: ^Compiler, pattern: string, ci: bool, slot, ncaps: int, line: int) {
	stars, ok := glob_stars(pattern)
	if !ok {
		c_error(c, line, "malformed pattern \"%s\" (unclosed '[' or trailing '\\')", pattern)
		return
	}
	if ncaps > stars {
		c_error(c, line, "pattern \"%s\" has %d '*' but %d capture(s) are named", pattern, stars, ncaps)
		return
	}
	if ncaps > MAX_CAPTURES {
		c_error(c, line, "at most %d captures per pattern", MAX_CAPTURES)
		return
	}
	packed := slot | (ncaps << 16) | ((1 if ci else 0) << 30)
	emit(c, .Glob_Match, str_const_index(c, pattern), packed)
}

// Emits a comparison of two values of type t; ci: 0 ==, 3 <=, 5 >=.
@(private)
emit_compare :: proc(c: ^Compiler, t: ^Type, ci: int, line: int) {
	#partial switch t.kind {
	case .Int, .Enum, .Rune:
		ops := [6]Op{.Eq_I, .Ne_I, .Lt_U, .Le_U, .Gt_U, .Ge_U} if is_unsigned_scalar(t.scalar) else [6]Op{.Eq_I, .Ne_I, .Lt_I, .Le_I, .Gt_I, .Ge_I}
		emit(c, ops[ci])
		return
	case .Float:
		ops := [6]Op{.Eq_F, .Ne_F, .Lt_F, .Le_F, .Gt_F, .Ge_F}
		emit(c, ops[ci])
		return
	case .String:
		emit(c, .Cmp_S, ci)
		return
	case .Bool:
		if ci == 0 {
			emit(c, .Eq_B)
			return
		}
		c_error(c, line, "ranges are not defined for bool")
		return
	}
	c_error(c, line, "cannot match on '%s'", type_name(t))
}

// match: no fallthrough; each case tests its labels in order, then its
// guard, then runs its body and jumps to the end. Captures from a `like`
// pattern are string locals scoped to their case.
@(private)
compile_match :: proc(c: ^Compiler, n: ^Node) {
	prog := c.prog
	push_scope(c)
	st := expr(c, n.a, nil)
	#partial switch st.kind {
	case .Int, .Enum, .Union, .String, .Float, .Bool, .Rune, .Interface:
	case:
		if !c.failed do c_error(c, n.line, "cannot match on '%s' (use int, enum, union, string, float, bool or interface)", type_name(st))
		pop_scope(c)
		return
	}
	subj := alloc_slot(c, false, st)
	emit(c, .Store_Local, subj)
	append(&c.loops, new_loop(c, true))

	fails := make([dynamic]int, context.temp_allocator)
	ends := make([dynamic]int, context.temp_allocator)
	default_case: ^Node

	for cl in n.list {
		if c.failed do break
		if cl.bval {
			if default_case != nil do c_error(c, cl.line, "match has more than one default")
			default_case = cl
			continue
		}
		for j in fails do patch(c, j, here(c))
		clear(&fails)
		push_scope(c)

		cap_slot := 0
		if len(cl.names) > 0 {
			if len(cl.list) != 1 || cl.list[0].kind != .Like {
				c_error(c, cl.line, "captures need a case with exactly one like/ilike pattern")
			}
			for name, i in cl.names {
				s := declare_local(c, name, prog.t_string, cl.line)
				if i == 0 do cap_slot = s
			}
		}

		type_bind_name := ""
		type_bind_t: ^Type
		union_bind_idx := -1
		union_bind_t: ^Type
		success := make([dynamic]int, context.temp_allocator)
		for lab in cl.list {
			c.line = lab.line
			#partial switch lab.kind {
			case .Is:
				if st.kind != .Interface {
					c_error(c, lab.line, "type case requires an interface or Any subject, got '%s'", type_name(st))
					break
				}
				tt := resolve_type(c, lab.texpr)
				if lab.name != "" {
					if len(cl.list) != 1 {
						c_error(c, lab.line, "type case binding '%s' needs a case with a single type", lab.name)
					}
					type_bind_name = lab.name
					type_bind_t = tt
				}
				emit(c, .Load_Local, subj)
				emit(c, .Is, tt.index)
				append(&success, emit(c, .Jmp_True))
			case .Like:
				if st.kind != .String {
					c_error(c, lab.line, "like/ilike patterns need a string subject, got '%s'", type_name(st))
					break
				}
				emit(c, .Load_Local, subj)
				emit_glob(c, lab.sval, lab.bval, cap_slot, len(cl.names), lab.line)
				append(&success, emit(c, .Jmp_True))
			case .Enum_Sel:
				if st.kind == .Union {
					vi, found := union_variant_index(st, lab.name)
					if !found {
						c_error(c, lab.line, "union '%s' has no variant '%s'", st.name, lab.name)
						break
					}
					if cl.name != "" {
						if len(cl.list) != 1 do c_error(c, lab.line, "a union payload binding needs one variant per case")
						union_bind_idx = vi
						union_bind_t = st.union_variants[vi].payload
					}
					emit(c, .Load_Local, subj)
					emit(c, .Union_Is, vi)
					append(&success, emit(c, .Jmp_True))
				} else {
					emit(c, .Load_Local, subj)
					expr_to(c, lab, st)
					emit_compare(c, st, 0, lab.line)
					append(&success, emit(c, .Jmp_True))
				}
			case .Range:
				emit(c, .Load_Local, subj)
				expr_to(c, lab.a, st)
				emit_compare(c, st, 5, lab.line) // subject >= lo
				skip := emit(c, .Jmp_False)
				emit(c, .Load_Local, subj)
				expr_to(c, lab.b, st)
				emit_compare(c, st, 3, lab.line) // subject <= hi
				append(&success, emit(c, .Jmp_True))
				patch(c, skip, here(c))
			case:
				if st.kind == .Union {
					c_error(c, lab.line, "union '%s' cases must name a variant, such as '.Move'", st.name)
					break
				}
				emit(c, .Load_Local, subj)
				expr_to(c, lab, st)
				emit_compare(c, st, 0, lab.line)
				append(&success, emit(c, .Jmp_True))
			}
		}
		append(&fails, emit(c, .Jmp))
		for j in success do patch(c, j, here(c))
		if type_bind_name != "" && type_bind_t != nil {
			bslot := declare_local(c, type_bind_name, type_bind_t, cl.line)
			emit(c, .Load_Local, subj)
			emit(c, .Cast, type_bind_t.index)
			emit(c, .Store_Local, bslot)
		}
		if cl.name != "" {
			if st.kind != .Union {
				c_error(c, cl.line, "payload binding is only valid for a union variant")
			} else if union_bind_idx >= 0 && union_bind_t != nil {
				if len(union_bind_t.fields) == 0 {
					c_error(c, cl.line, "union variant '%s' has no payload to bind", st.union_variants[union_bind_idx].name)
				} else {
					bslot := declare_local(c, cl.name, union_bind_t, cl.line)
					emit(c, .Load_Local, subj)
					emit(c, .Union_Payload, union_bind_idx)
					emit(c, .Store_Local, bslot)
				}
			}
		}
		if cl.b != nil {
			expr_to(c, cl.b, prog.t_bool)
			append(&fails, emit(c, .Jmp_False))
		}
		for s in cl.c.list do stmt(c, s)
		pop_scope(c)
		append(&ends, emit(c, .Jmp))
	}

	for j in fails do patch(c, j, here(c))
	if default_case != nil {
		push_scope(c)
		for s in default_case.c.list do stmt(c, s)
		pop_scope(c)
	}
	end := here(c)
	for j in ends do patch(c, j, end)
	end_loop(c, end, end)
	pop_scope(c) // releases the subject

	// Exhaustive enum match checking: `match! (mode) { ... }`
	if n.bval && st.kind == .Enum && default_case == nil {
		covered := make(map[i64]bool, len(st.enum_vals), context.temp_allocator)
		for cl in n.list {
			if cl.bval || cl.b != nil do continue // guarded cases don't guarantee coverage
			for lab in cl.list {
				if lab.kind == .Enum_Sel {
					if ev, ok := enum_value(st, lab.name); ok do covered[ev] = true
				} else if lab.kind == .Member && enum_type_named(c, lab.a) == st {
					if ev, ok := enum_value(st, lab.name); ok do covered[ev] = true
				} else if lab.kind == .Int_Lit {
					covered[lab.ival] = true
				}
			}
		}
		missing := make([dynamic]string, context.temp_allocator)
		for mname, mi in st.enum_names {
			if !covered[st.enum_vals[mi]] do append(&missing, mname)
		}
		if len(missing) > 0 {
			c_error(c, n.line, "exhaustive match! on enum '%s' is missing case(s): %s (add them or a 'default:')",
				st.name, fmt.tprintf("%v", missing[:]))
		}
	} else if n.bval && st.kind == .Union && default_case == nil {
		covered := make([]bool, len(st.union_variants), context.temp_allocator)
		for cl in n.list {
			if cl.bval || cl.b != nil do continue
			for lab in cl.list {
				if lab.kind != .Enum_Sel do continue
				if vi, ok := union_variant_index(st, lab.name); ok {
					covered[vi] = true
					if len(st.union_variants[vi].payload.fields) > 0 && cl.name == "" {
						c_error(c, cl.line, "exhaustive match! on payload variant '%s.%s' must bind its payload", st.name, lab.name)
					}
				}
			}
		}
		missing := make([dynamic]string, context.temp_allocator)
		for v, i in st.union_variants {
			if !covered[i] do append(&missing, v.name)
		}
		if len(missing) > 0 {
			c_error(c, n.line, "exhaustive match! on union '%s' is missing case(s): %s (add them or a 'default:')",
				st.name, fmt.tprintf("%v", missing[:]))
		}
	} else if n.bval && default_case == nil && st.kind != .Enum && st.kind != .Union {
		c_error(c, n.line, "match! requires an enum or union subject, got '%s'", type_name(st))
	}
}

@(private)
union_variant_index :: proc(t: ^Type, name: string) -> (int, bool) {
	if t == nil || t.kind != .Union do return -1, false
	for variant, i in t.union_variants {
		if variant.name == name do return i, true
	}
	return -1, false
}

// --- maps -------------------------------------------------------------------------------

// {"a": 1, "b": 2} with a map type from context
@(private)
compile_map_lit :: proc(c: ^Compiler, n: ^Node, mt: ^Type) -> ^Type {
	for k, i in n.list {
		if n.names[i] != "" || n.vals[i] == nil {
			c_error(c, k.line, "map literal entries are written key: value")
			return c.prog.t_void
		}
		expr_to(c, k, mt.key)
		expr_to(c, n.vals[i], mt.elem)
	}
	emit(c, .Make_Map, mt.index, len(n.list))
	return mt
}

// m.has(k), m.get(k, default), m.remove(k), m.clear(), m.keys(), m.values()
// The receiver (the map) is already on the stack.
@(private)
compile_map_method :: proc(c: ^Compiler, n: ^Node, mt: ^Type) -> ^Type {
	prog := c.prog
	name := n.a.name
	want_args := -1
	switch name {
	case "has", "remove":        want_args = 1
	case "get":                  want_args = 2
	case "clear", "keys", "values": want_args = 0
	}
	if want_args < 0 {
		c_error(c, n.line, "'%s' has no method '%s' (maps have has, get, remove, clear, keys and values)", type_name(mt), name)
		return prog.t_void
	}
	if len(n.list) != want_args {
		c_error(c, n.line, "%s() expects %d argument(s), got %d", name, want_args, len(n.list))
		return prog.t_void
	}
	switch name {
	case "has":
		expr_to(c, n.list[0], mt.key)
		emit(c, .Map_Has)
		return prog.t_bool
	case "remove":
		expr_to(c, n.list[0], mt.key)
		emit(c, .Map_Remove)
		return prog.t_bool
	case "get":
		expr_to(c, n.list[0], mt.key)
		expr_to(c, n.list[1], mt.elem)
		emit(c, .Map_Get_Or)
		return mt.elem
	case "clear":
		emit(c, .Map_Clear)
		return prog.t_void
	case "keys":
		st := slice_of(prog, mt.key)
		emit(c, .Map_Keys, st.index)
		return st
	case "values":
		st := slice_of(prog, mt.elem)
		emit(c, .Map_Values, st.index)
		return st
	}
	return prog.t_void
}

// for (K k : m)  or  for (K k, V v : m), in insertion order.
// The map is already on the stack and a scope is open.
@(private)
compile_for_each_map :: proc(c: ^Compiler, n: ^Node, mt: ^Type) {
	map_slot := alloc_slot(c, false, mt)
	emit(c, .Store_Local, map_slot)
	cursor := alloc_slot(c, false, c.prog.t_int)
	emit_int(c, 0)
	emit(c, .Store_Local, cursor)
	loop_ctx := new_loop(c)

	top := here(c)
	emit(c, .Load_Local, map_slot)
	emit(c, .Map_Next, cursor) // -> key value true | false
	jf := emit(c, .Jmp_False)

	push_scope(c)
	val_slot := -1
	if n.c != nil {
		vt := mt.elem
		if n.c.texpr != nil do vt = resolve_type(c, n.c.texpr)
		coerce(c, mt.elem, vt, n.line)
		val_slot = declare_local(c, n.c.name, vt, n.line)
		emit(c, .Store_Local, val_slot)
	} else {
		emit(c, .Pop)
	}
	kt := mt.key
	if n.texpr != nil do kt = resolve_type(c, n.texpr)
	coerce(c, mt.key, kt, n.line)
	key_slot := declare_local(c, n.name, kt, n.line)
	emit(c, .Store_Local, key_slot)

	append(&c.loops, loop_ctx)
	stmt(c, n.b)
	cont := here(c)
	pop_scope(c) // releases the loop variables every iteration
	emit(c, .Jmp, top)
	end_loop(c, cont, here(c))
	patch(c, jf, here(c))
	// in case the loop was left with break
	emit(c, .Clear_Local, key_slot)
	if val_slot >= 0 do emit(c, .Clear_Local, val_slot)
	pop_scope(c) // releases the hidden reference to the map
}

// io.send(x), io.recv(), io.try_recv(), io.pending(), io.close(), io.closed()
// The queue is already on the stack.
@(private)
compile_queue_method :: proc(c: ^Compiler, n: ^Node) -> ^Type {
	prog := c.prog
	name := n.a.name
	want_args := 0
	if name == "send" do want_args = 1
	if len(n.list) != want_args {
		c_error(c, n.line, "%s() expects %d argument(s), got %d", name, want_args, len(n.list))
		return prog.t_void
	}
	switch name {
	case "send":
		expr_to(c, n.list[0], prog.t_any)
		emit(c, .Queue_Send)
		return prog.t_bool
	case "recv":
		emit(c, .Queue_Recv, 0)
		return prog.t_any
	case "try_recv":
		emit(c, .Queue_Recv, 1)
		return prog.t_any
	case "pending":
		emit(c, .Queue_Pending)
		return prog.t_int
	case "close":
		emit(c, .Queue_Close)
		return prog.t_void
	case "closed":
		emit(c, .Queue_Closed)
		return prog.t_bool
	}
	c_error(c, n.line, "MessageQueue has no method '%s' (it has send, recv, try_recv, pending, close and closed)", name)
	return prog.t_void
}

// for (string ch : s): characters (grapheme clusters), as views of s
// for (rune r : s):    code points, like Odin's `for r in s` (invalid bytes give U+FFFD)
// With two variables the first is the byte offset where the item starts.
// `auto` means characters.
@(private)
compile_for_each_string :: proc(c: ^Compiler, n: ^Node) {
	prog := c.prog
	seq_slot := alloc_slot(c, false, prog.t_string)
	emit(c, .Store_Local, seq_slot)
	cursor := alloc_slot(c, false, c.prog.t_int)
	emit_int(c, 0)
	emit(c, .Store_Local, cursor)

	elem_texpr := n.texpr
	elem_name := n.name
	if n.c != nil {
		if n.texpr != nil && resolve_type(c, n.texpr).kind != .Int {
			c_error(c, n.line, "the first variable of a two-variable string loop is the byte offset (an int)")
		}
		elem_texpr = n.c.texpr
		elem_name = n.c.name
	}
	elem_t := prog.t_string
	if elem_texpr != nil {
		elem_t = resolve_type(c, elem_texpr)
		if elem_t.kind != .Rune && elem_t.kind != .String {
			c_error(c, n.line, "iterate a string as characters, `for (string ch : s)`, or as code points, `for (rune r : s)` (use s[i] for bytes)")
			pop_scope(c)
			return
		}
	}

	loop_ctx := new_loop(c)
	top := here(c)
	emit(c, .Load_Local, seq_slot)
	emit(c, Op.Str_Next_Char if elem_t.kind == .String else Op.Str_Next, cursor) // -> byte_index item true | false
	jf := emit(c, .Jmp_False)

	push_scope(c)
	rune_slot := declare_local(c, elem_name, elem_t, n.line)
	emit(c, .Store_Local, rune_slot)
	if n.c != nil {
		emit(c, .Store_Local, declare_local(c, n.name, prog.t_int, n.line))
	} else {
		emit(c, .Pop)
	}

	append(&c.loops, loop_ctx)
	stmt(c, n.b)
	cont := here(c)
	pop_scope(c)
	emit(c, .Jmp, top)
	end_loop(c, cont, here(c))
	patch(c, jf, here(c))
	pop_scope(c)
}

// for (int i : lo..hi) — half-open [lo, hi) integer range loop.
@(private)
compile_for_range :: proc(c: ^Compiler, n: ^Node) {
	prog := c.prog
	if n.c != nil {
		c_error(c, n.line, "range loop 'for (int i : lo..hi)' takes one loop variable")
		pop_scope(c)
		return
	}
	var_t := prog.t_int
	if n.texpr != nil {
		var_t = resolve_type(c, n.texpr)
		if var_t.kind != .Int {
			c_error(c, n.line, "range loop variable must be 'int', got '%s'", type_name(var_t))
			pop_scope(c)
			return
		}
	}
	expr_to(c, n.a.a, prog.t_int)
	idx_slot := alloc_slot(c, false, prog.t_int)
	emit(c, .Store_Local, idx_slot)
	expr_to(c, n.a.b, prog.t_int)
	end_slot := alloc_slot(c, false, prog.t_int)
	emit(c, .Store_Local, end_slot)

	loop_ctx := new_loop(c)
	top := here(c)
	emit(c, .Load_Local, idx_slot)
	emit(c, .Load_Local, end_slot)
	emit(c, .Lt_I)
	jf := emit(c, .Jmp_False)

	push_scope(c)
	var_slot := declare_local(c, n.name, prog.t_int, n.line)
	emit(c, .Load_Local, idx_slot)
	emit(c, .Store_Local, var_slot)

	append(&c.loops, loop_ctx)
	stmt(c, n.b)
	cont := here(c)
	pop_scope(c)
	emit(c, .Load_Local, idx_slot)
	emit_int(c, 1)
	emit(c, .Add_I)
	emit(c, .Store_Local, idx_slot)
	emit(c, .Jmp, top)

	end_loop(c, cont, here(c))
	patch(c, jf, here(c))
	pop_scope(c)
}
