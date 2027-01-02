package loki

import "core:fmt"
import "core:strings"

// ---------------------------------------------------------------------------
// Bytecode verifier for .lasm programs.
//
// Validates operand/index bounds, jump targets, packed operand encodings,
// stack depth balance across all merge points, coarse value kinds, and
// control-flow termination.
// ---------------------------------------------------------------------------

@(private) VERIFY_MAX_STACK :: 256
@(private) VERIFY_MAX_MARKS :: 64

@(private)
VKind :: enum u8 {
	Unknown,
	Scalar,
	Pod_Inline,
	Ref,
	Err,
}

@(private)
VState :: struct {
	visited: bool,
	exact:   bool,
	depth:   int,
	kinds:   [VERIFY_MAX_STACK]VKind,
	marks:   [VERIFY_MAX_MARKS]i16, // -1 if unknown
}

@(private)
vkind_of_type :: proc(t: ^Type) -> VKind {
	if t == nil do return .Unknown
	switch t.kind {
	case .Int, .Float, .Bool, .Enum, .Rune:
		return .Scalar
	case .Struct, .Union:
		if t.is_value && t.layout == .Inline do return .Pod_Inline
		return .Ref
	case .Fixed_Array:
		if t.layout == .Inline do return .Pod_Inline
		return .Ref
	case .Result, .Interface:
		return .Unknown
	case .Void, .Null, .String, .Slice, .Map, .Func, .Queue, .Binary, .Type, .Table:
		return .Ref
	}
	return .Unknown
}

@(private)
vkind_of_const :: proc(v: Value) -> VKind {
	#partial switch v.kind {
	case .Int, .UInt, .Float, .Bool: return .Scalar
	case .Str, .Bin, .Func, .Nil:    return .Ref
	case .Err:                       return .Err
	}
	return .Unknown
}

@(private)
vkind_merge :: proc(a, b: VKind) -> VKind {
	if a == b do return a
	return .Unknown
}

@(private)
verify_err :: proc(f: ^Func, ip: int, msg: string) -> string {
	line := 0
	if ip >= 0 && ip < len(f.lines) do line = int(f.lines[ip])
	if f.file != "" && line > 0 {
		return fmt.aprintf("%s:%d: %s: %s", f.file, line, f.name, msg)
	}
	return fmt.aprintf("%s (ip %d): %s", f.name, ip, msg)
}

@(private)
verify_func_bounds :: proc(prog: ^Program, f: ^Func) -> string {
	n_code := len(f.code)
	if n_code == 0 {
		return fmt.aprintf("%s: function has no instructions", f.name)
	}
	n_consts  := len(prog.consts)
	n_types   := len(prog.types)
	n_funcs   := len(prog.funcs)
	n_names   := len(prog.names)
	n_globals := len(prog.globals)
	n_locals  := f.n_locals

	for ins, ip in f.code {
		switch ins.op {
		case .Nop, .Push_Nil, .Pop, .Copy_Struct, .Index, .Set_Index, .Set_Val_Index,
		     .Str_Index, .Len, .Add_I, .Sub_I, .Mul_I, .Div_I, .Mod_I, .And_I, .Or_I,
		     .Xor_I, .Shl_I, .Shr_I, .Div_U, .Mod_U, .Shr_U, .Add_F, .Sub_F, .Mul_F,
		     .Div_F, .Mod_F, .Neg_I, .Neg_F, .Not, .BNot, .Eq_I, .Ne_I, .Lt_I, .Le_I,
		     .Gt_I, .Ge_I, .Lt_U, .Le_U, .Gt_U, .Ge_U, .Eq_F, .Ne_F, .Lt_F, .Le_F,
		     .Gt_F, .Ge_F, .Eq_B, .Ne_B, .Eq_Ref, .Ne_Ref, .Eq_Val, .Ne_Val, .Concat,
		     .F2I, .F2U, .B2I, .Ret, .Ret_Void, .Missing_Ret, .To_Err, .From_Err,
		     .Rune_Str, .To_Str, .To_Bin, .Type_Of, .Clone, .Collect, .Slice_Pop,
		     .Slice_Clear, .Map_Get, .Map_Get_Or, .Map_Set, .Map_Has, .Map_Remove,
		     .Map_Clear, .Spawn, .Queue_Send, .Queue_Pending, .Queue_Close, .Queue_Closed,
		     .Union_Is, .Union_Payload:

		case .Const, .Const_Val:
			if int(ins.a) < 0 || int(ins.a) >= n_consts {
				return verify_err(f, ip, fmt.tprintf("const index %d out of range", ins.a))
			}

		case .Dup:
			if ins.a != 1 && ins.a != 2 {
				return verify_err(f, ip, fmt.tprintf("dup count must be 1 or 2, got %d", ins.a))
			}

		case .Load_Local, .Load_Local_Val, .Store_Local, .Store_Local_Val, .Inc_Local_I,
		     .Take_Local, .Clear_Local, .Index_Local, .Set_Index_Local, .Mark,
		     .Str_Next, .Str_Next_Char, .Map_Next:
			if int(ins.a) < 0 || int(ins.a) >= n_locals {
				return verify_err(f, ip, fmt.tprintf("local slot %d out of range (n_locals=%d)", ins.a, n_locals))
			}

		case .Drop_To:
			if ins.a != -1 && (int(ins.a) < 0 || int(ins.a) >= n_locals) {
				return verify_err(f, ip, fmt.tprintf("drop_to slot %d out of range", ins.a))
			}

		case .Load_Global, .Store_Global:
			if int(ins.a) < 0 || int(ins.a) >= n_globals {
				return verify_err(f, ip, fmt.tprintf("global index %d out of range", ins.a))
			}

		case .Init_Check:
			if int(ins.a) < 0 || int(ins.a) >= n_globals {
				return verify_err(f, ip, fmt.tprintf("init_check global index %d out of range", ins.a))
			}
			if int(ins.b) < 0 || int(ins.b) >= n_code {
				return verify_err(f, ip, fmt.tprintf("init_check jump target %d out of range", ins.b))
			}

		case .Jmp, .Jmp_False, .Jmp_True, .Jmp_Ok:
			if int(ins.a) < 0 || int(ins.a) >= n_code {
				return verify_err(f, ip, fmt.tprintf("jump target %d out of range", ins.a))
			}

		case .Field, .Set_Field, .Set_Val_Field:
			if ins.a < 0 {
				return verify_err(f, ip, fmt.tprintf("negative field index %d", ins.a))
			}

		case .Slice:
			if ins.a < 0 || ins.a > 3 {
				return verify_err(f, ip, fmt.tprintf("invalid slice flags %d", ins.a))
			}

		case .Fixed_To_Slice:
			if int(ins.a) < 0 || int(ins.a) >= n_types || prog.types[ins.a].kind != .Slice {
				return verify_err(f, ip, fmt.tprintf("fixed_to_slice expects slice type index, got %d", ins.a))
			}
			if ins.b < 0 || ins.b > 3 {
				return verify_err(f, ip, fmt.tprintf("invalid fixed_to_slice flags %d", ins.b))
			}

		case .Cmp_S:
			if ins.a < 0 || ins.a > 5 {
				return verify_err(f, ip, fmt.tprintf("invalid cmp_s operator %d", ins.a))
			}

		case .I2F, .U2F:
			if ins.a < 0 {
				return verify_err(f, ip, fmt.tprintf("negative conversion depth %d", ins.a))
			}

		case .Narrow:
			if ins.a < 0 || ins.a > i32(max(Scalar_Kind)) {
				return verify_err(f, ip, fmt.tprintf("invalid narrow scalar kind %d", ins.a))
			}

		case .Call, .Call_Method:
			if int(ins.a) < 0 || int(ins.a) >= n_funcs {
				return verify_err(f, ip, fmt.tprintf("call target index %d out of range", ins.a))
			}
			callee := prog.funcs[ins.a]
			if ins.b < 0 || int(ins.b) != len(callee.params) {
				return verify_err(f, ip, fmt.tprintf("call '%s' expects %d arg(s), got %d", callee.name, len(callee.params), ins.b))
			}
			if ins.op == .Call_Method && ins.b < 1 {
				return verify_err(f, ip, fmt.tprintf("call_method '%s' requires receiver argument", callee.name))
			}

		case .Make_Bound:
			if int(ins.a) < 0 || int(ins.a) >= n_funcs {
				return verify_err(f, ip, fmt.tprintf("make_bound target %d out of range", ins.a))
			}

		case .Make_Closure:
			if int(ins.a) < 0 || int(ins.a) >= n_funcs {
				return verify_err(f, ip, fmt.tprintf("make_closure target %d out of range", ins.a))
			}
			callee := prog.funcs[ins.a]
			if ins.b < 0 || int(ins.b) != callee.n_captures {
				return verify_err(f, ip, fmt.tprintf("make_closure '%s' expects %d capture(s), got %d", callee.name, callee.n_captures, ins.b))
			}

		case .Load_Capture:
			if int(ins.a) < 0 || int(ins.a) >= f.n_captures {
				return verify_err(f, ip, fmt.tprintf("capture index %d out of range (n_captures=%d)", ins.a, f.n_captures))
			}

		case .Call_Iface:
			if int(ins.a) < 0 || int(ins.a) >= n_names {
				return verify_err(f, ip, fmt.tprintf("call_iface name index %d out of range", ins.a))
			}
			if ins.b < 1 {
				return verify_err(f, ip, "call_iface requires receiver argument")
			}

		case .Iface_Field, .Iface_Set_Field, .Make_Bound_Iface:
			if int(ins.a) < 0 || int(ins.a) >= n_names {
				return verify_err(f, ip, fmt.tprintf("name index %d out of range", ins.a))
			}

		case .Call_Value:
			if ins.b < 0 {
				return verify_err(f, ip, "negative call_value argc")
			}

		case .Call_Field:
			if ins.a < 0 || (ins.b & 0xFFFF) < 0 {
				return verify_err(f, ip, "invalid call_field operand")
			}

		case .Make_Struct:
			if int(ins.a) < 0 || int(ins.a) >= n_types || prog.types[ins.a].kind != .Struct {
				return verify_err(f, ip, fmt.tprintf("make_struct expects struct type index, got %d", ins.a))
			}
		case .Make_Union:
			if int(ins.a) < 0 || int(ins.a) >= n_types || prog.types[ins.a].kind != .Union {
				return verify_err(f, ip, fmt.tprintf("make_union expects union type index, got %d", ins.a))
			}
			if ins.b < 0 || int(ins.b) >= len(prog.types[ins.a].union_variants) {
				return verify_err(f, ip, "make_union variant index out of range")
			}

		case .Make_Array:
			if int(ins.a) < 0 || int(ins.a) >= n_types || prog.types[ins.a].kind != .Slice {
				return verify_err(f, ip, fmt.tprintf("make_array expects slice type index, got %d", ins.a))
			}
			if ins.b < 0 {
				return verify_err(f, ip, "negative make_array count")
			}

		case .Make_Slice, .Own_Slice, .Slice_Push, .Slice_Remove, .Map_Keys, .Map_Values:
			if int(ins.a) < 0 || int(ins.a) >= n_types || prog.types[ins.a].kind != .Slice {
				return verify_err(f, ip, fmt.tprintf("%v expects slice type index, got %d", ins.op, ins.a))
			}

		case .Make_Fixed_Array:
			if int(ins.a) < 0 || int(ins.a) >= n_types || prog.types[ins.a].kind != .Fixed_Array {
				return verify_err(f, ip, fmt.tprintf("make_fixed_array expects fixed array type index, got %d", ins.a))
			}
			if ins.b < 0 || int(ins.b) > prog.types[ins.a].array_len {
				return verify_err(f, ip, fmt.tprintf("make_fixed_array count %d exceeds length %d", ins.b, prog.types[ins.a].array_len))
			}

		case .Make_Map:
			if int(ins.a) < 0 || int(ins.a) >= n_types || prog.types[ins.a].kind != .Map {
				return verify_err(f, ip, fmt.tprintf("make_map expects map type index, got %d", ins.a))
			}
			if ins.b < 0 {
				return verify_err(f, ip, "negative make_map pair count")
			}

		case .Zero, .Is, .Cast, .Box:
			if int(ins.a) < 0 || int(ins.a) >= n_types {
				return verify_err(f, ip, fmt.tprintf("%v type index %d out of range", ins.op, ins.a))
			}

		case .Enum_Str:
			if int(ins.a) < 0 || int(ins.a) >= n_types || prog.types[ins.a].kind != .Enum {
				return verify_err(f, ip, fmt.tprintf("enum_str expects enum type index, got %d", ins.a))
			}

		case .Glob_Match:
			if int(ins.a) < 0 || int(ins.a) >= n_consts || prog.consts[ins.a].kind != .Str {
				return verify_err(f, ip, "glob_match expects string pattern constant")
			}
			slot := int(ins.b & 0xFFFF)
			ncaps := int((ins.b >> 16) & 0x3FFF)
			if ncaps > MAX_CAPTURES {
				return verify_err(f, ip, fmt.tprintf("glob_match capture count %d exceeds %d", ncaps, MAX_CAPTURES))
			}
			if ncaps > 0 && slot + ncaps > n_locals {
				return verify_err(f, ip, fmt.tprintf("glob_match captures [%d..%d) exceed n_locals (%d)", slot, slot + ncaps, n_locals))
			}

		case .Print:
			if ins.a < 0 do return verify_err(f, ip, "negative print argc")

		case .Format:
			if ins.a < 1 do return verify_err(f, ip, "format requires at least 1 argument")

		case .Assert, .Slice_Sort, .Queue_Recv:
			if ins.a != 0 && ins.a != 1 {
				return verify_err(f, ip, fmt.tprintf("invalid %v flag %d", ins.op, ins.a))
			}

		case .Run_Query:
			if int(ins.a) < 0 || int(ins.a) >= len(prog.queries) {
				return verify_err(f, ip, fmt.tprintf("run_query index %d out of range", ins.a))
			}
		}
	}
	return ""
}

@(private)
verify_iface_ret_arity :: proc(prog: ^Program, name: string) -> int {
	// Returns 0 if all matching interface/method sigs are void, 1 if all non-void, -1 if mixed/unknown.
	saw_void := false
	saw_val := false
	for t in prog.types {
		if t.kind != .Interface && t.kind != .Struct do continue
		for m in t.methods {
			if m.name != name do continue
			if m.ret != nil && m.ret.kind == .Void do saw_void = true
			else do saw_val = true
		}
	}
	if saw_void && !saw_val do return 0
	if saw_val && !saw_void do return 1
	return -1
}

@(private)
verify_func_flow :: proc(prog: ^Program, f: ^Func) -> string {
	n := len(f.code)
	states := make([]VState, n, context.temp_allocator)
	queue := make([dynamic]int, 0, n, context.temp_allocator)

	init_state := VState{visited = true, exact = true, depth = 0}
	for &m in init_state.marks do m = -1
	states[0] = init_state
	append(&queue, 0)

	merge_into :: proc(f: ^Func, states: []VState, queue: ^[dynamic]int, target: int, incoming: VState, from_ip: int) -> string {
		dst := &states[target]
		if !dst.visited {
			s := incoming
			s.visited = true
			dst^ = s
			append(queue, target)
			return ""
		}
		changed := false
		if dst.exact && incoming.exact {
			if dst.depth != incoming.depth {
				return verify_err(f, target, fmt.tprintf("stack depth mismatch at merge from ip %d (%d vs %d)", from_ip, dst.depth, incoming.depth))
			}
			for i in 0 ..< dst.depth {
				mk := vkind_merge(dst.kinds[i], incoming.kinds[i])
				if mk != dst.kinds[i] {
					dst.kinds[i] = mk
					changed = true
				}
			}
		} else if dst.exact && !incoming.exact {
			dst.exact = false
			changed = true
		}
		for i in 0 ..< VERIFY_MAX_MARKS {
			if dst.marks[i] != incoming.marks[i] && dst.marks[i] != -1 {
				dst.marks[i] = -1
				changed = true
			}
		}
		if changed do append(queue, target)
		return ""
	}

	pop_k :: proc(f: ^Func, ip: int, s: ^VState, count: int) -> (VKind, string) {
		if !s.exact do return .Unknown, ""
		if s.depth < count {
			return .Unknown, verify_err(f, ip, fmt.tprintf("stack underflow: need %d, have %d", count, s.depth))
		}
		top := s.kinds[s.depth - 1] if s.depth > 0 else VKind.Unknown
		s.depth -= count
		return top, ""
	}

	push_k :: proc(f: ^Func, ip: int, s: ^VState, k: VKind) -> string {
		if !s.exact do return ""
		if s.depth >= VERIFY_MAX_STACK {
			return verify_err(f, ip, "stack overflow")
		}
		s.kinds[s.depth] = k
		s.depth += 1
		return ""
	}

	check_not_kind :: proc(f: ^Func, ip: int, s: ^VState, offset_from_top: int, bad: VKind, msg: string) -> string {
		if !s.exact || s.depth <= offset_from_top do return ""
		if s.kinds[s.depth - 1 - offset_from_top] == bad {
			return verify_err(f, ip, msg)
		}
		return ""
	}

	q_head := 0
	for q_head < len(queue) {
		ip := queue[q_head]
		q_head += 1
		s := states[ip]
		ins := f.code[ip]
		falls_through := true
		err := ""

		switch ins.op {
		case .Nop:

		case .Const, .Const_Val:
			err = push_k(f, ip, &s, vkind_of_const(prog.consts[ins.a]))

		case .Push_Nil:
			err = push_k(f, ip, &s, .Ref)

		case .Pop:
			_, err = pop_k(f, ip, &s, 1)

		case .Dup:
			if s.exact {
				cnt := int(ins.a)
				if s.depth < cnt {
					err = verify_err(f, ip, fmt.tprintf("dup %d underflow (have %d)", cnt, s.depth))
					break
				}
				if s.depth + cnt > VERIFY_MAX_STACK {
					err = verify_err(f, ip, "dup stack overflow")
					break
				}
				for k in 0 ..< cnt {
					s.kinds[s.depth + k] = s.kinds[s.depth - cnt + k]
				}
				s.depth += cnt
			}

		case .Load_Local, .Load_Local_Val, .Take_Local:
			err = push_k(f, ip, &s, .Unknown)

		case .Store_Local, .Store_Local_Val:
			_, err = pop_k(f, ip, &s, 1)

		case .Inc_Local_I, .Clear_Local:

		case .Load_Global:
			err = push_k(f, ip, &s, vkind_of_type(prog.globals[ins.a].type))

		case .Store_Global:
			_, err = pop_k(f, ip, &s, 1)

		case .Field:
			if err = check_not_kind(f, ip, &s, 0, .Scalar, "field access on scalar value"); err != "" do break
			if err = check_not_kind(f, ip, &s, 0, .Err, "field access on unboxed error result"); err != "" do break
			_, err = pop_k(f, ip, &s, 1)
			if err == "" do err = push_k(f, ip, &s, .Unknown)

		case .Set_Field:
			if err = check_not_kind(f, ip, &s, 1, .Scalar, "set_field on scalar value"); err != "" do break
			if err = check_not_kind(f, ip, &s, 1, .Err, "set_field on unboxed error result"); err != "" do break
			_, err = pop_k(f, ip, &s, 2)

		case .Set_Val_Field:
			if err = check_not_kind(f, ip, &s, 1, .Scalar, "set_val_field on scalar value"); err != "" do break
			if err = check_not_kind(f, ip, &s, 1, .Err, "set_val_field on unboxed error result"); err != "" do break
			_, err = pop_k(f, ip, &s, 2)
			if err == "" do err = push_k(f, ip, &s, .Unknown)

		case .Copy_Struct:
			if err = check_not_kind(f, ip, &s, 0, .Scalar, "copy_struct on scalar value"); err != "" do break
			if err = check_not_kind(f, ip, &s, 0, .Err, "copy_struct on error result"); err != "" do break
			_, err = pop_k(f, ip, &s, 1)
			if err == "" do err = push_k(f, ip, &s, .Unknown)

		case .Index:
			if err = check_not_kind(f, ip, &s, 1, .Scalar, "index on scalar value"); err != "" do break
			if err = check_not_kind(f, ip, &s, 1, .Err, "index on error result"); err != "" do break
			_, err = pop_k(f, ip, &s, 2)
			if err == "" do err = push_k(f, ip, &s, .Unknown)

		case .Set_Index:
			if err = check_not_kind(f, ip, &s, 2, .Scalar, "set_index on scalar value"); err != "" do break
			if err = check_not_kind(f, ip, &s, 2, .Err, "set_index on error result"); err != "" do break
			_, err = pop_k(f, ip, &s, 3)

		case .Set_Val_Index:
			if err = check_not_kind(f, ip, &s, 2, .Scalar, "set_val_index on scalar value"); err != "" do break
			if err = check_not_kind(f, ip, &s, 2, .Err, "set_val_index on error result"); err != "" do break
			_, err = pop_k(f, ip, &s, 3)
			if err == "" do err = push_k(f, ip, &s, .Unknown)

		case .Index_Local:
			_, err = pop_k(f, ip, &s, 1)
			if err == "" do err = push_k(f, ip, &s, .Unknown)

		case .Set_Index_Local:
			_, err = pop_k(f, ip, &s, 2)

		case .Str_Index:
			_, err = pop_k(f, ip, &s, 2)
			if err == "" do err = push_k(f, ip, &s, .Scalar)

		case .Slice:
			pops := 1 + int(ins.a & 1) + int((ins.a >> 1) & 1)
			_, err = pop_k(f, ip, &s, pops)
			if err == "" do err = push_k(f, ip, &s, .Ref)

		case .Fixed_To_Slice:
			pops := 1 + int(ins.b & 1) + int((ins.b >> 1) & 1)
			_, err = pop_k(f, ip, &s, pops)
			if err == "" do err = push_k(f, ip, &s, .Ref)

		case .Len:
			_, err = pop_k(f, ip, &s, 1)
			if err == "" do err = push_k(f, ip, &s, .Scalar)

		case .Add_I, .Sub_I, .Mul_I, .Div_I, .Mod_I, .And_I, .Or_I, .Xor_I, .Shl_I, .Shr_I,
		     .Div_U, .Mod_U, .Shr_U, .Add_F, .Sub_F, .Mul_F, .Div_F, .Mod_F,
		     .Eq_I, .Ne_I, .Lt_I, .Le_I, .Gt_I, .Ge_I, .Lt_U, .Le_U, .Gt_U, .Ge_U,
		     .Eq_F, .Ne_F, .Lt_F, .Le_F, .Gt_F, .Ge_F, .Eq_B, .Ne_B:
			if err = check_not_kind(f, ip, &s, 0, .Ref, "scalar op on reference value"); err != "" do break
			if err = check_not_kind(f, ip, &s, 1, .Ref, "scalar op on reference value"); err != "" do break
			if err = check_not_kind(f, ip, &s, 0, .Err, "scalar op on error result"); err != "" do break
			if err = check_not_kind(f, ip, &s, 1, .Err, "scalar op on error result"); err != "" do break
			_, err = pop_k(f, ip, &s, 2)
			if err == "" do err = push_k(f, ip, &s, .Scalar)

		case .Neg_I, .Neg_F, .Not, .BNot, .F2I, .F2U, .B2I, .Narrow:
			if err = check_not_kind(f, ip, &s, 0, .Ref, "scalar unary op on reference value"); err != "" do break
			if err = check_not_kind(f, ip, &s, 0, .Err, "scalar unary op on error result"); err != "" do break
			_, err = pop_k(f, ip, &s, 1)
			if err == "" do err = push_k(f, ip, &s, .Scalar)

		case .I2F, .U2F:
			if s.exact {
				idx := s.depth - 1 - int(ins.a)
				if idx < 0 {
					err = verify_err(f, ip, fmt.tprintf("%v depth %d underflow (have %d)", ins.op, ins.a, s.depth))
					break
				}
				if s.kinds[idx] == .Ref || s.kinds[idx] == .Err {
					err = verify_err(f, ip, fmt.tprintf("%v on non-scalar value", ins.op))
					break
				}
				s.kinds[idx] = .Scalar
			}

		case .Eq_Ref, .Ne_Ref, .Eq_Val, .Ne_Val, .Cmp_S:
			_, err = pop_k(f, ip, &s, 2)
			if err == "" do err = push_k(f, ip, &s, .Scalar)

		case .Concat:
			_, err = pop_k(f, ip, &s, 2)
			if err == "" do err = push_k(f, ip, &s, .Ref)

		case .Jmp:
			err = merge_into(f, states, &queue, int(ins.a), s, ip)
			falls_through = false

		case .Jmp_False, .Jmp_True:
			if err = check_not_kind(f, ip, &s, 0, .Ref, "branch condition is a reference value"); err != "" do break
			if err = check_not_kind(f, ip, &s, 0, .Err, "branch condition is an error result"); err != "" do break
			_, err = pop_k(f, ip, &s, 1)
			if err == "" do err = merge_into(f, states, &queue, int(ins.a), s, ip)

		case .Init_Check:
			err = merge_into(f, states, &queue, int(ins.b), s, ip)

		case .Jmp_Ok:
			if s.exact && s.depth < 1 {
				err = verify_err(f, ip, "jmp_ok underflow")
				break
			}
			taken := s
			if taken.exact do taken.kinds[taken.depth - 1] = .Unknown
			err = merge_into(f, states, &queue, int(ins.a), taken, ip)
			if s.exact do s.kinds[s.depth - 1] = .Err

		case .To_Err:
			if err = check_not_kind(f, ip, &s, 0, .Scalar, "to_err expects Error struct, got scalar"); err != "" do break
			if err = check_not_kind(f, ip, &s, 0, .Pod_Inline, "to_err expects Error struct, got inline value struct"); err != "" do break
			if err = check_not_kind(f, ip, &s, 0, .Err, "to_err on value that is already an error result"); err != "" do break
			_, err = pop_k(f, ip, &s, 1)
			if err == "" do err = push_k(f, ip, &s, .Err)

		case .From_Err:
			if err = check_not_kind(f, ip, &s, 0, .Scalar, "from_err on scalar value"); err != "" do break
			if err = check_not_kind(f, ip, &s, 0, .Pod_Inline, "from_err on inline value struct"); err != "" do break
			_, err = pop_k(f, ip, &s, 1)
			if err == "" do err = push_k(f, ip, &s, .Ref)

		case .Mark:
			slot := int(ins.a)
			if slot >= 0 && slot < VERIFY_MAX_MARKS {
				s.marks[slot] = i16(s.depth) if s.exact else -1
			}

		case .Drop_To:
			if ins.a == -1 {
				s.depth = 0
				s.exact = true
			} else if int(ins.a) >= 0 && int(ins.a) < VERIFY_MAX_MARKS && s.marks[ins.a] >= 0 {
				md := int(s.marks[ins.a])
				if s.exact && md <= s.depth {
					s.depth = md
				} else {
					s.exact = false
				}
			} else {
				s.exact = false
			}

		case .Call, .Call_Method:
			callee := prog.funcs[ins.a]
			_, err = pop_k(f, ip, &s, int(ins.b))
			if err == "" && callee.ret != nil && callee.ret.kind != .Void {
				err = push_k(f, ip, &s, vkind_of_type(callee.ret))
			}

		case .Call_Iface:
			_, err = pop_k(f, ip, &s, int(ins.b))
			if err == "" {
				arity := verify_iface_ret_arity(prog, prog.names[ins.a])
				if arity == 1 {
					err = push_k(f, ip, &s, .Unknown)
				} else if arity < 0 {
					s.exact = false
				}
			}

		case .Call_Value:
			_, err = pop_k(f, ip, &s, int(ins.b) + 1)
			if err == "" {
				// Dynamic call may be void or return 1 value; keep conservative when followed by ret_void.
				if ip + 1 < n && f.code[ip + 1].op == .Ret_Void && (!s.exact || s.depth == 0) {
					// void call
				} else {
					s.exact = false
				}
			}

		case .Call_Field:
			if err = check_not_kind(f, ip, &s, int(ins.b & 0xFFFF), .Scalar, "call_field on scalar value"); err != "" do break
			if err = check_not_kind(f, ip, &s, int(ins.b & 0xFFFF), .Err, "call_field on error result"); err != "" do break
			_, err = pop_k(f, ip, &s, int(ins.b & 0xFFFF) + 1)
			if err == "" {
				if ip + 1 < n && f.code[ip + 1].op == .Ret_Void && (!s.exact || s.depth == 0) {
					// void call
				} else {
					s.exact = false
				}
			}

		case .Ret:
			if f.ret == nil || f.ret.kind == .Void {
				err = verify_err(f, ip, "ret used in void function")
				break
			}
			if f.ret.kind != .Result {
				if err = check_not_kind(f, ip, &s, 0, .Err, "returning unboxed error from non-Result function"); err != "" do break
			}
			_, err = pop_k(f, ip, &s, 1)
			falls_through = false

		case .Ret_Void:
			if f.ret != nil && f.ret.kind != .Void {
				err = verify_err(f, ip, "ret_void used in non-void function")
				break
			}
			falls_through = false

		case .Missing_Ret:
			falls_through = false

		case .Make_Struct:
			t := prog.types[ins.a]
			_, err = pop_k(f, ip, &s, len(t.fields))
			if err == "" do err = push_k(f, ip, &s, vkind_of_type(t))

		case .Make_Union:
			_, err = pop_k(f, ip, &s, 1)
			if err == "" do err = push_k(f, ip, &s, .Ref)

		case .Union_Is:
			_, err = pop_k(f, ip, &s, 1)
			if err == "" do err = push_k(f, ip, &s, .Scalar)

		case .Union_Payload:
			_, err = pop_k(f, ip, &s, 1)
			if err == "" do err = push_k(f, ip, &s, .Unknown)

		case .Make_Array:
			_, err = pop_k(f, ip, &s, int(ins.b))
			if err == "" do err = push_k(f, ip, &s, .Ref)

		case .Make_Fixed_Array:
			t := prog.types[ins.a]
			_, err = pop_k(f, ip, &s, int(ins.b))
			if err == "" do err = push_k(f, ip, &s, vkind_of_type(t))

		case .Make_Slice:
			_, err = pop_k(f, ip, &s, 1)
			if err == "" do err = push_k(f, ip, &s, .Ref)

		case .Zero:
			err = push_k(f, ip, &s, vkind_of_type(prog.types[ins.a]))

		case .Enum_Str, .Rune_Str, .To_Str, .To_Bin:
			_, err = pop_k(f, ip, &s, 1)
			if err == "" do err = push_k(f, ip, &s, .Ref)

		case .Type_Of:
			_, err = pop_k(f, ip, &s, 1)
			if err == "" do err = push_k(f, ip, &s, .Ref)

		case .Own_Slice, .Clone, .Cast, .Box:
			_, err = pop_k(f, ip, &s, 1)
			if err == "" do err = push_k(f, ip, &s, .Unknown)

		case .Collect:
			err = push_k(f, ip, &s, .Scalar)

		case .Str_Next, .Str_Next_Char, .Map_Next:
			_, err = pop_k(f, ip, &s, 1)
			if err != "" do break
			if ip + 1 < n && f.code[ip + 1].op == .Jmp_False {
				jf := f.code[ip + 1]
				err = merge_into(f, states, &queue, int(jf.a), s, ip + 1)
				if err != "" do break
				k1 := VKind.Scalar if ins.op != .Map_Next else .Unknown
				k2 := VKind.Scalar if ins.op == .Str_Next else (.Ref if ins.op == .Str_Next_Char else .Unknown)
				if err = push_k(f, ip, &s, k1); err != "" do break
				if err = push_k(f, ip, &s, k2); err != "" do break
				if ip + 2 >= n {
					err = verify_err(f, ip + 1, "control reaches end of function without return")
					break
				}
				err = merge_into(f, states, &queue, ip + 2, s, ip + 1)
				falls_through = false
			} else {
				s.exact = false
			}

		case .Glob_Match:
			_, err = pop_k(f, ip, &s, 1)
			if err == "" do err = push_k(f, ip, &s, .Scalar)

		case .Print:
			_, err = pop_k(f, ip, &s, int(ins.a))

		case .Format:
			_, err = pop_k(f, ip, &s, int(ins.a))
			if err == "" do err = push_k(f, ip, &s, .Ref)

		case .Assert:
			_, err = pop_k(f, ip, &s, 1 + int(ins.a))

		case .Iface_Field:
			_, err = pop_k(f, ip, &s, 1)
			if err == "" do err = push_k(f, ip, &s, .Unknown)

		case .Iface_Set_Field:
			_, err = pop_k(f, ip, &s, 2)

		case .Is:
			_, err = pop_k(f, ip, &s, 1)
			if err == "" do err = push_k(f, ip, &s, .Scalar)

		case .Slice_Push, .Slice_Remove:
			_, err = pop_k(f, ip, &s, 2)
			if err == "" do err = push_k(f, ip, &s, .Ref)

		case .Slice_Pop:
			_, err = pop_k(f, ip, &s, 1)
			if err == "" do err = push_k(f, ip, &s, .Ref)
			if err == "" do err = push_k(f, ip, &s, .Unknown)

		case .Slice_Clear:
			_, err = pop_k(f, ip, &s, 1)
			if err == "" do err = push_k(f, ip, &s, .Ref)

		case .Slice_Sort:
			_, err = pop_k(f, ip, &s, 1 + int(ins.a))

		case .Make_Map:
			_, err = pop_k(f, ip, &s, int(ins.b) * 2)
			if err == "" do err = push_k(f, ip, &s, .Ref)

		case .Map_Get:
			_, err = pop_k(f, ip, &s, 2)
			if err == "" do err = push_k(f, ip, &s, .Unknown)

		case .Map_Get_Or:
			_, err = pop_k(f, ip, &s, 3)
			if err == "" do err = push_k(f, ip, &s, .Unknown)

		case .Map_Set:
			_, err = pop_k(f, ip, &s, 3)

		case .Map_Has, .Map_Remove:
			_, err = pop_k(f, ip, &s, 2)
			if err == "" do err = push_k(f, ip, &s, .Scalar)

		case .Map_Clear:
			_, err = pop_k(f, ip, &s, 1)

		case .Map_Keys, .Map_Values:
			_, err = pop_k(f, ip, &s, 1)
			if err == "" do err = push_k(f, ip, &s, .Ref)

		case .Make_Bound, .Make_Bound_Iface:
			if err = check_not_kind(f, ip, &s, 0, .Scalar, "bound method on scalar value"); err != "" do break
			if err = check_not_kind(f, ip, &s, 0, .Err, "bound method on error result"); err != "" do break
			_, err = pop_k(f, ip, &s, 1)
			if err == "" do err = push_k(f, ip, &s, .Ref)

		case .Make_Closure:
			_, err = pop_k(f, ip, &s, int(ins.b))
			if err == "" do err = push_k(f, ip, &s, .Ref)

		case .Load_Capture:
			err = push_k(f, ip, &s, .Unknown)

		case .Spawn:
			_, err = pop_k(f, ip, &s, 2)
			if err == "" do err = push_k(f, ip, &s, .Ref)

		case .Queue_Send:
			_, err = pop_k(f, ip, &s, 2)
			if err == "" do err = push_k(f, ip, &s, .Scalar)

		case .Queue_Recv:
			_, err = pop_k(f, ip, &s, 1)
			if err == "" do err = push_k(f, ip, &s, .Unknown)

		case .Queue_Pending, .Queue_Closed:
			_, err = pop_k(f, ip, &s, 1)
			if err == "" do err = push_k(f, ip, &s, .Scalar)

		case .Queue_Close:
			_, err = pop_k(f, ip, &s, 1)

		case .Run_Query:
			nsrc := int(ins.b & 0xFFFF)
			nprm := int(ins.b >> 16)
			_, err = pop_k(f, ip, &s, nsrc + nprm)
			if err == "" do err = push_k(f, ip, &s, .Ref)
		}

		if err != "" do return err
		if falls_through {
			if ip + 1 >= n {
				return verify_err(f, ip, "control reaches end of function without return")
			}
			if merr := merge_into(f, states, &queue, ip + 1, s, ip); merr != "" do return merr
		}
	}
	return ""
}

// Verifies a compiled or assembled Program. Returns "" on success, or an error string.
verify_program :: proc(prog: ^Program) -> string {
	if prog == nil do return "no program"
	for f in prog.funcs {
		if f.native != nil do continue
		if err := verify_func_bounds(prog, f); err != "" do return err
		if err := verify_func_flow(prog, f); err != "" do return err
	}
	return ""
}
