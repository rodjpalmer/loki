package loki

import "core:fmt"
import "core:math"
import "core:strconv"
import "core:strings"

// ---------------------------------------------------------------------------
// Round-trip .lasm disassembler.
//
// Emits valid .lasm source that re-assembles via vm_load_asm and passes
// verify_program.
// ---------------------------------------------------------------------------

@(private)
dis_quote :: proc(b: ^strings.Builder, s: string, binary := false) {
	if binary do strings.write_byte(b, 'b')
	strings.write_byte(b, '"')
	for i in 0 ..< len(s) {
		ch := s[i]
		switch ch {
		case '\\': strings.write_string(b, `\\`)
		case '"':  strings.write_string(b, `\"`)
		case '\n': strings.write_string(b, `\n`)
		case '\r': strings.write_string(b, `\r`)
		case '\t': strings.write_string(b, `\t`)
		case 0:    strings.write_string(b, `\0`)
		case:
			if binary || ch < 32 || ch >= 127 {
				fmt.sbprintf(b, `\x%02x`, ch)
			} else {
				strings.write_byte(b, ch)
			}
		}
	}
	strings.write_byte(b, '"')
}

@(private)
dis_safe_ident :: proc(raw: string, allocator := context.temp_allocator) -> string {
	needs := false
	for i in 0 ..< len(raw) {
		c := raw[i]
		ok := (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_' || c == '.'
		if !ok { needs = true; break }
	}
	if !needs do return raw
	b := strings.builder_make(allocator)
	for i in 0 ..< len(raw) {
		c := raw[i]
		ok := (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_' || c == '.'
		if ok do strings.write_byte(&b, c)
		else if c == ' ' do continue
		else do strings.write_byte(&b, '_')
	}
	return strings.to_string(b)
}

@(private)
dis_type_str :: proc(t: ^Type, allocator := context.temp_allocator) -> string {
	if t == nil do return "void"
	switch t.kind {
	case .Slice:
		return fmt.aprintf("%s[]", dis_type_str(t.elem, allocator), allocator = allocator)
	case .Fixed_Array:
		return fmt.aprintf("%s[%d]", dis_type_str(t.elem, allocator), t.array_len, allocator = allocator)
	case .Map:
		return fmt.aprintf("map[%s]%s", dis_type_str(t.key, allocator), dis_type_str(t.elem, allocator), allocator = allocator)
	case .Result:
		return fmt.aprintf("%s!", dis_type_str(t.elem, allocator), allocator = allocator)
	case .Union:
		return t.name
	case .Func:
		b := strings.builder_make(allocator)
		strings.write_string(&b, "fn(")
		for p, i in t.params {
			if i > 0 do strings.write_string(&b, ", ")
			strings.write_string(&b, dis_type_str(p, allocator))
		}
		strings.write_string(&b, ") -> ")
		strings.write_string(&b, dis_type_str(t.ret, allocator))
		return strings.to_string(b)
	case .Table:
		return "Any"
	case .Void, .Null, .Int, .Float, .Bool, .String, .Struct, .Interface, .Enum, .Queue, .Rune, .Binary, .Type:
		return dis_safe_ident(t.name, allocator)
	}
	return "Any"
}

@(private)
dis_float_str :: proc(f: f64, allocator := context.temp_allocator) -> string {
	if math.is_nan(f) do return "0.0"
	if math.is_inf(f, 1) do return "1e308"
	if math.is_inf(f, -1) do return "-1e308"
	buf: [64]u8
	s := strconv.write_float(buf[:], f, 'g', 17, 64)
	s = strings.trim_prefix(s, "+")
	if !strings.contains_any(s, ".eE") {
		return fmt.aprintf("%s.0", s, allocator = allocator)
	}
	return strings.clone(s, allocator)
}

@(private)
dis_const :: proc(b: ^strings.Builder, prog: ^Program, v: Value, fn_names: map[int]string) {
	switch v.kind {
	case .Int:   fmt.sbprintf(b, "%d", v.i)
	case .UInt:  fmt.sbprintf(b, "%du", v.uv)
	case .Float: strings.write_string(b, dis_float_str(v.f))
	case .Bool:  strings.write_string(b, "true" if v.b else "false")
	case .Nil:   strings.write_string(b, "null")
	case .Str:   dis_quote(b, str_view(v), false)
	case .Bin:   dis_quote(b, str_view(v), true)
	case .Func:
		fo := (^Func_Obj)(v.obj)
		if fo != nil && fo.func != nil {
			fmt.sbprintf(b, "fn %s", fn_names[fo.func.index])
		} else {
			strings.write_string(b, "null")
		}
	case .Slice, .Struct, .Packed, .Pod, .Map, .Queue, .Type, .Err:
		strings.write_string(b, "null")
	}
}

@(private)
dis_scalar_name :: proc(s: Scalar_Kind) -> string {
	switch s {
	case .None: return "none"
	case .I8:   return "i8"
	case .I16:  return "i16"
	case .I32:  return "i32"
	case .I64:  return "i64"
	case .U8:   return "u8"
	case .U16:  return "u16"
	case .U32:  return "u32"
	case .U64:  return "u64"
	case .F32:  return "f32"
	case .F64:  return "f64"
	case .Bool: return "bool"
	}
	return "none"
}

@(private)
dis_cmp_op :: proc(a: i32) -> string {
	switch a {
	case 0: return "=="
	case 1: return "!="
	case 2: return "<"
	case 3: return "<="
	case 4: return ">"
	case 5: return ">="
	}
	return "=="
}

@(private)
dis_emit_func :: proc(b: ^strings.Builder, prog: ^Program, f: ^Func, test_name: string, fn_names: map[int]string, implicit_this: bool) {
	if test_name != "" {
		strings.write_string(b, "test ")
		dis_quote(b, test_name, false)
		strings.write_string(b, " {\n")
	} else {
		fmt.sbprintf(b, "fn %s(", fn_names[f.index])
		pi := 0
		if implicit_this && f.owner != nil {
			fmt.sbprintf(b, "%s _this", dis_type_str(f.owner))
			pi = 1
		}
		for p, i in f.params {
			if pi > 0 do strings.write_string(b, ", ")
			fmt.sbprintf(b, "%s _p%d", dis_type_str(p), i)
			pi += 1
		}
		fmt.sbprintf(b, ") -> %s", dis_type_str(f.ret))
		if f.n_captures > 0 do fmt.sbprintf(b, " captures %d", f.n_captures)
		if f.has_this do strings.write_string(b, " this")
		strings.write_string(b, " {\n")
	}

	// Collect jump targets -> @L0, @L1, ...
	label_of := make(map[int]string, context.temp_allocator)
	next_lbl := 0
	for ins in f.code {
		target := -1
		#partial switch ins.op {
		case .Jmp, .Jmp_False, .Jmp_True, .Jmp_Ok: target = int(ins.a)
		case .Init_Check:                          target = int(ins.b)
		}
		if target >= 0 {
			if _, ok := label_of[target]; !ok {
				label_of[target] = fmt.tprintf("L%d", next_lbl)
				next_lbl += 1
			}
		}
	}

	cur_line := i32(0)
	for ins, ip in f.code {
		if lbl, ok := label_of[ip]; ok {
			fmt.sbprintf(b, "@%s:\n", lbl)
		}
		if ip < len(f.lines) && f.lines[ip] > 0 && f.lines[ip] != cur_line {
			cur_line = f.lines[ip]
			fmt.sbprintf(b, "    .line %d\n", cur_line)
		}
		strings.write_string(b, "    ")
		switch ins.op {
		case .Nop:             strings.write_string(b, "nop")
		case .Push_Nil:        strings.write_string(b, "push_nil")
		case .Pop:             strings.write_string(b, "pop")
		case .Copy_Struct:     strings.write_string(b, "copy_struct")
		case .Index:           strings.write_string(b, "index")
		case .Set_Index:       strings.write_string(b, "set_index")
		case .Set_Val_Index:   strings.write_string(b, "set_val_index")
		case .Str_Index:       strings.write_string(b, "str_index")
		case .Len:             strings.write_string(b, "len")
		case .Add_I:           strings.write_string(b, "add_i")
		case .Sub_I:           strings.write_string(b, "sub_i")
		case .Mul_I:           strings.write_string(b, "mul_i")
		case .Div_I:           strings.write_string(b, "div_i")
		case .Mod_I:           strings.write_string(b, "mod_i")
		case .And_I:           strings.write_string(b, "and_i")
		case .Or_I:            strings.write_string(b, "or_i")
		case .Xor_I:           strings.write_string(b, "xor_i")
		case .Shl_I:           strings.write_string(b, "shl_i")
		case .Shr_I:           strings.write_string(b, "shr_i")
		case .Div_U:           strings.write_string(b, "div_u")
		case .Mod_U:           strings.write_string(b, "mod_u")
		case .Shr_U:           strings.write_string(b, "shr_u")
		case .Add_F:           strings.write_string(b, "add_f")
		case .Sub_F:           strings.write_string(b, "sub_f")
		case .Mul_F:           strings.write_string(b, "mul_f")
		case .Div_F:           strings.write_string(b, "div_f")
		case .Mod_F:           strings.write_string(b, "mod_f")
		case .Neg_I:           strings.write_string(b, "neg_i")
		case .Neg_F:           strings.write_string(b, "neg_f")
		case .Not:             strings.write_string(b, "not")
		case .BNot:            strings.write_string(b, "bnot")
		case .Eq_I:            strings.write_string(b, "eq_i")
		case .Ne_I:            strings.write_string(b, "ne_i")
		case .Lt_I:            strings.write_string(b, "lt_i")
		case .Le_I:            strings.write_string(b, "le_i")
		case .Gt_I:            strings.write_string(b, "gt_i")
		case .Ge_I:            strings.write_string(b, "ge_i")
		case .Lt_U:            strings.write_string(b, "lt_u")
		case .Le_U:            strings.write_string(b, "le_u")
		case .Gt_U:            strings.write_string(b, "gt_u")
		case .Ge_U:            strings.write_string(b, "ge_u")
		case .Eq_F:            strings.write_string(b, "eq_f")
		case .Ne_F:            strings.write_string(b, "ne_f")
		case .Lt_F:            strings.write_string(b, "lt_f")
		case .Le_F:            strings.write_string(b, "le_f")
		case .Gt_F:            strings.write_string(b, "gt_f")
		case .Ge_F:            strings.write_string(b, "ge_f")
		case .Eq_B:            strings.write_string(b, "eq_b")
		case .Ne_B:            strings.write_string(b, "ne_b")
		case .Eq_Ref:          strings.write_string(b, "eq_ref")
		case .Ne_Ref:          strings.write_string(b, "ne_ref")
		case .Eq_Val:          strings.write_string(b, "eq_val")
		case .Ne_Val:          strings.write_string(b, "ne_val")
		case .Concat:          strings.write_string(b, "concat")
		case .F2I:             strings.write_string(b, "f2i")
		case .F2U:             strings.write_string(b, "f2u")
		case .B2I:             strings.write_string(b, "b2i")
		case .Ret:             strings.write_string(b, "ret")
		case .Ret_Void:        strings.write_string(b, "ret_void")
		case .Missing_Ret:     strings.write_string(b, "missing_ret")
		case .To_Err:          strings.write_string(b, "to_err")
		case .From_Err:        strings.write_string(b, "from_err")
		case .Rune_Str:        strings.write_string(b, "rune_str")
		case .To_Str:          strings.write_string(b, "to_str")
		case .To_Bin:          strings.write_string(b, "to_bin")
		case .Type_Of:         strings.write_string(b, "type_of")
		case .Clone:           strings.write_string(b, "clone")
		case .Collect:         strings.write_string(b, "collect")
		case .Slice_Pop:       strings.write_string(b, "slice_pop")
		case .Slice_Clear:     strings.write_string(b, "slice_clear")
		case .Map_Get:         strings.write_string(b, "map_get")
		case .Map_Get_Or:      strings.write_string(b, "map_get_or")
		case .Map_Set:         strings.write_string(b, "map_set")
		case .Map_Has:         strings.write_string(b, "map_has")
		case .Map_Remove:      strings.write_string(b, "map_remove")
		case .Map_Clear:       strings.write_string(b, "map_clear")
		case .Spawn:           strings.write_string(b, "spawn")
		case .Queue_Send:      strings.write_string(b, "queue_send")
		case .Queue_Pending:   strings.write_string(b, "queue_pending")
		case .Queue_Close:     strings.write_string(b, "queue_close")
		case .Queue_Closed:    strings.write_string(b, "queue_closed")

		case .Const:
			strings.write_string(b, "const ")
			dis_const(b, prog, prog.consts[ins.a], fn_names)
		case .Const_Val:
			strings.write_string(b, "const_val ")
			dis_const(b, prog, prog.consts[ins.a], fn_names)
		case .Dup:             fmt.sbprintf(b, "dup %d", ins.a)
		case .I2F:             fmt.sbprintf(b, "i2f %d", ins.a)
		case .U2F:             fmt.sbprintf(b, "u2f %d", ins.a)
		case .Narrow:          fmt.sbprintf(b, "narrow %s", dis_scalar_name(Scalar_Kind(ins.a)))
		case .Cmp_S:           fmt.sbprintf(b, "cmp_s %s", dis_cmp_op(ins.a))

		case .Load_Local:      fmt.sbprintf(b, "load_local $%d", ins.a)
		case .Load_Local_Val:  fmt.sbprintf(b, "load_local_val $%d", ins.a)
		case .Store_Local:     fmt.sbprintf(b, "store_local $%d", ins.a)
		case .Store_Local_Val: fmt.sbprintf(b, "store_local_val $%d", ins.a)
		case .Take_Local:      fmt.sbprintf(b, "take_local $%d", ins.a)
		case .Clear_Local:     fmt.sbprintf(b, "clear_local $%d", ins.a)
		case .Mark:            fmt.sbprintf(b, "mark $%d", ins.a)
		case .Str_Next:        fmt.sbprintf(b, "str_next $%d", ins.a)
		case .Str_Next_Char:   fmt.sbprintf(b, "str_next_char $%d", ins.a)
		case .Map_Next:        fmt.sbprintf(b, "map_next $%d", ins.a)
		case .Inc_Local_I:     fmt.sbprintf(b, "inc_local_i $%d %d", ins.a, ins.b)
		case .Index_Local:
			if ins.b != 0 do fmt.sbprintf(b, "index_local $%d prim", ins.a)
			else do fmt.sbprintf(b, "index_local $%d", ins.a)
		case .Set_Index_Local:
			if ins.b != 0 do fmt.sbprintf(b, "set_index_local $%d prim", ins.a)
			else do fmt.sbprintf(b, "set_index_local $%d", ins.a)
		case .Drop_To:
			if ins.a < 0 do strings.write_string(b, "drop_to frame")
			else do fmt.sbprintf(b, "drop_to $%d", ins.a)

		case .Load_Global:     fmt.sbprintf(b, "load_global %s", dis_safe_ident(prog.globals[ins.a].name))
		case .Store_Global:    fmt.sbprintf(b, "store_global %s", dis_safe_ident(prog.globals[ins.a].name))
		case .Init_Check:      fmt.sbprintf(b, "init_check %s @%s", dis_safe_ident(prog.globals[ins.a].name), label_of[int(ins.b)])

		case .Field:           fmt.sbprintf(b, "field #%d", ins.a)
		case .Set_Field:       fmt.sbprintf(b, "set_field #%d", ins.a)
		case .Set_Val_Field:   fmt.sbprintf(b, "set_val_field #%d", ins.a)

		case .Slice:
			strings.write_string(b, "slice")
			if ins.a & 1 != 0 do strings.write_string(b, " lo")
			if ins.a & 2 != 0 do strings.write_string(b, " hi")
		case .Fixed_To_Slice:
			fmt.sbprintf(b, "fixed_to_slice %s", dis_type_str(prog.types[ins.a]))
			if ins.b & 1 != 0 do strings.write_string(b, " lo")
			if ins.b & 2 != 0 do strings.write_string(b, " hi")

		case .Jmp:             fmt.sbprintf(b, "jmp @%s", label_of[int(ins.a)])
		case .Jmp_False:       fmt.sbprintf(b, "jmp_false @%s", label_of[int(ins.a)])
		case .Jmp_True:        fmt.sbprintf(b, "jmp_true @%s", label_of[int(ins.a)])
		case .Jmp_Ok:          fmt.sbprintf(b, "jmp_ok @%s", label_of[int(ins.a)])

		case .Call:            fmt.sbprintf(b, "call %s %d", fn_names[int(ins.a)], ins.b)
		case .Call_Method:     fmt.sbprintf(b, "call_method %s %d", fn_names[int(ins.a)], ins.b)
		case .Call_Iface:      fmt.sbprintf(b, "call_iface %s %d", prog.names[ins.a], ins.b)
		case .Call_Value:      fmt.sbprintf(b, "call_value %d", ins.b)
		case .Call_Field:
			fmt.sbprintf(b, "call_field #%d %d", ins.a, ins.b & 0xFFFF)
			if ins.b >> 16 != 0 do strings.write_string(b, " self")

		case .Iface_Field:      fmt.sbprintf(b, "iface_field %s", prog.names[ins.a])
		case .Iface_Set_Field:  fmt.sbprintf(b, "iface_set_field %s", prog.names[ins.a])
		case .Make_Bound_Iface: fmt.sbprintf(b, "make_bound_iface %s", prog.names[ins.a])
		case .Make_Bound:       fmt.sbprintf(b, "make_bound %s", fn_names[int(ins.a)])
		case .Make_Closure:     fmt.sbprintf(b, "make_closure %s %d", fn_names[int(ins.a)], ins.b)
		case .Load_Capture:     fmt.sbprintf(b, "load_capture %d", ins.a)

		case .Make_Struct:      fmt.sbprintf(b, "make_struct %s", dis_type_str(prog.types[ins.a]))
		case .Make_Union:       fmt.sbprintf(b, "make_union %s.%s", dis_type_str(prog.types[ins.a]), prog.types[ins.a].union_variants[ins.b].name)
		case .Union_Is:         fmt.sbprintf(b, "union_is %d", ins.a)
		case .Union_Payload:    fmt.sbprintf(b, "union_payload %d", ins.a)
		case .Make_Slice:       fmt.sbprintf(b, "make_slice %s", dis_type_str(prog.types[ins.a]))
		case .Zero:             fmt.sbprintf(b, "zero %s", dis_type_str(prog.types[ins.a]))
		case .Enum_Str:         fmt.sbprintf(b, "%s %s", "enum_text" if ins.b != 0 else "enum_str", dis_type_str(prog.types[ins.a]))
		case .Box:              fmt.sbprintf(b, "box %s", dis_type_str(prog.types[ins.a]))
		case .Own_Slice:        fmt.sbprintf(b, "own_slice %s", dis_type_str(prog.types[ins.a]))
		case .Is:               fmt.sbprintf(b, "is %s", dis_type_str(prog.types[ins.a]))
		case .Cast:             fmt.sbprintf(b, "cast %s", dis_type_str(prog.types[ins.a]))
		case .Slice_Push:       fmt.sbprintf(b, "slice_push %s", dis_type_str(prog.types[ins.a]))
		case .Slice_Remove:     fmt.sbprintf(b, "slice_remove %s", dis_type_str(prog.types[ins.a]))
		case .Map_Keys:         fmt.sbprintf(b, "map_keys %s", dis_type_str(prog.types[ins.a]))
		case .Map_Values:       fmt.sbprintf(b, "map_values %s", dis_type_str(prog.types[ins.a]))
		case .Make_Array:       fmt.sbprintf(b, "make_array %s %d", dis_type_str(prog.types[ins.a]), ins.b)
		case .Make_Fixed_Array: fmt.sbprintf(b, "make_fixed_array %s %d", dis_type_str(prog.types[ins.a]), ins.b)
		case .Make_Map:         fmt.sbprintf(b, "make_map %s %d", dis_type_str(prog.types[ins.a]), ins.b)

		case .Print:            fmt.sbprintf(b, "print %d", ins.a)
		case .Format:           fmt.sbprintf(b, "format %d", ins.a)
		case .Assert:
			if ins.a != 0 do strings.write_string(b, "assert msg")
			else do strings.write_string(b, "assert")
		case .Slice_Sort:
			if ins.a != 0 do strings.write_string(b, "slice_sort cmp")
			else do strings.write_string(b, "slice_sort")
		case .Queue_Recv:
			if ins.a != 0 do strings.write_string(b, "queue_recv nowait")
			else do strings.write_string(b, "queue_recv")
		case .Glob_Match:
			strings.write_string(b, "glob_match ")
			dis_quote(b, str_view(prog.consts[ins.a]), false)
			slot := int(ins.b & 0xFFFF)
			ncaps := int((ins.b >> 16) & 0x3FFF)
			ci := (ins.b >> 30) & 1 != 0
			fmt.sbprintf(b, " $%d %d", slot, ncaps)
			if ci do strings.write_string(b, " ci")
		case .Run_Query:
			fmt.sbprintf(b, "// unsupported run_query %d %d\n    nop", ins.a, ins.b)
		}
		strings.write_byte(b, '\n')
	}
	strings.write_string(b, "}\n")
}

// Disassembles the loaded program (or one function if func_name != "") into valid .lasm.
vm_disassemble_asm :: proc(vm: ^VM, func_name := "") -> string {
	if vm.prog == nil do return ""
	prog := vm.prog
	b := strings.builder_make(context.temp_allocator)

	// Map func index -> safe unique .lasm name (re-link owner.method for generators/methods)
	fn_names := make(map[int]string, context.temp_allocator)
	owner_method_of := make(map[int]string, context.temp_allocator)
	for t in prog.types {
		if t.kind != .Struct do continue
		for m in t.methods {
			if m.func != nil {
				owner_method_of[m.func.index] = fmt.tprintf("%s.%s", dis_safe_ident(t.name), m.name)
			}
		}
	}
	used_names := make(map[string]int, context.temp_allocator)
	for f in prog.funcs {
		if f.native != nil {
			fn_names[f.index] = dis_safe_ident(f.name)
			continue
		}
		base := owner_method_of[f.index] if f.index in owner_method_of else dis_safe_ident(f.name)
		if cnt, dup := used_names[base]; dup {
			used_names[base] = cnt + 1
			fn_names[f.index] = fmt.tprintf("%s__%d", base, cnt + 1)
		} else {
			used_names[base] = 0
			fn_names[f.index] = base
		}
	}

	// Detect methods whose f.params excludes the implicit receiver (all .loki-compiled methods).
	call_method_has_extra := make(map[int]int, context.temp_allocator) // 1 = explicit this, 2 = implicit this
	for f in prog.funcs {
		if f.native != nil do continue
		for ins in f.code {
			if ins.op == .Call_Method {
				callee := prog.funcs[ins.a]
				if int(ins.b) == len(callee.params) + 1 do call_method_has_extra[callee.index] = 2
				else if int(ins.b) == len(callee.params) do call_method_has_extra[callee.index] = 1
			}
		}
	}

	// Select functions to emit
	emit_funcs := make([dynamic]^Func, context.temp_allocator)
	if func_name != "" {
		for f in prog.funcs {
			if f.name == func_name && f.native == nil {
				append(&emit_funcs, f)
				break
			}
		}
		if len(emit_funcs) == 0 {
			return fmt.tprintf("// no bytecode function '%s'\n", func_name)
		}
	} else {
		for f in prog.funcs {
			if f.native == nil do append(&emit_funcs, f)
		}
	}

	test_names := make(map[int]string, context.temp_allocator)
	for ti in prog.tests {
		if ti.func != nil do test_names[ti.func.index] = ti.name
	}

	// Collect referenced extern natives
	used_extern := make(map[int]bool, context.temp_allocator)
	for f in emit_funcs {
		for ins in f.code {
			#partial switch ins.op {
			case .Call, .Call_Method, .Make_Bound, .Make_Closure:
				callee := prog.funcs[ins.a]
				if callee.native != nil do used_extern[callee.index] = true
			case .Const, .Const_Val:
				v := prog.consts[ins.a]
				if v.kind == .Func {
					fo := (^Func_Obj)(v.obj)
					if fo != nil && fo.func != nil && fo.func.native != nil {
						used_extern[fo.func.index] = true
					}
				}
			}
		}
	}

	if len(prog.files) > 0 {
		strings.write_string(&b, ".file ")
		dis_quote(&b, prog.files[0], false)
		strings.write_string(&b, "\n\n")
	}

	// Emit referenced extern declarations
	for f in prog.funcs {
		if !used_extern[f.index] do continue
		fmt.sbprintf(&b, "extern fn %s(", fn_names[f.index])
		for p, i in f.params {
			if i > 0 do strings.write_string(&b, ", ")
			strings.write_string(&b, dis_type_str(p))
		}
		fmt.sbprintf(&b, ") -> %s\n", dis_type_str(f.ret))
	}
	if len(used_extern) > 0 do strings.write_byte(&b, '\n')

	if func_name == "" {
		// Emit non-builtin types (skip ErrorKind, Error, Any, and uninstantiated generic templates)
		for t in prog.types {
			if t.name == "" || t.name == "ErrorKind" || t.name == "Error" || t.name == "Any" do continue
			if t.origin_decl != nil && len(t.origin_args) == 0 do continue
			#partial switch t.kind {
			case .Enum:
				fmt.sbprintf(&b, "enum %s", dis_safe_ident(t.name))
				strings.write_string(&b, " {\n")
				for nm, i in t.enum_names {
					fmt.sbprintf(&b, "    %s = %d ", nm, t.enum_vals[i])
					dis_quote(&b, str_view(t.enum_texts[i]), false)
					strings.write_byte(&b, '\n')
				}
				strings.write_string(&b, "}\n")
			case .Struct:
				fmt.sbprintf(&b, "%s %s", "struct" if t.is_value else "class", dis_safe_ident(t.name))
				strings.write_string(&b, " {\n")
				for fld in t.fields {
					fmt.sbprintf(&b, "    %s %s\n", dis_type_str(fld.type), fld.name)
				}
				strings.write_string(&b, "}\n")
			case .Interface:
				fmt.sbprintf(&b, "interface %s", dis_safe_ident(t.name))
				strings.write_string(&b, " {\n")
				for fld in t.fields {
					fmt.sbprintf(&b, "    %s %s\n", dis_type_str(fld.type), fld.name)
				}
				for m in t.methods {
					fmt.sbprintf(&b, "    %s %s(", dis_type_str(m.ret), m.name)
					for p, pi in m.params {
						if pi > 0 do strings.write_string(&b, ", ")
						strings.write_string(&b, dis_type_str(p))
					}
					strings.write_string(&b, ")\n")
				}
				strings.write_string(&b, "}\n")
			}
		}

		// Emit globals
		for gi in prog.globals {
			fmt.sbprintf(&b, "%s %s %s\n", "global const" if gi.is_const else "global", dis_type_str(gi.type), dis_safe_ident(gi.name))
		}
		if len(prog.globals) > 0 do strings.write_byte(&b, '\n')
	}

	// Emit functions
	for f, i in emit_funcs {
		if i > 0 do strings.write_byte(&b, '\n')
		imp_this := false
		if f.owner != nil {
			if flag, ok := call_method_has_extra[f.index]; ok {
				imp_this = (flag == 2)
			} else if !strings.has_suffix(strings.to_lower(f.file), ".lasm") {
				imp_this = true
			}
		}
		dis_emit_func(&b, prog, f, test_names[f.index], fn_names, imp_this)
	}
	return strings.to_string(b)
}
