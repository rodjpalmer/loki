// Intel-syntax x86-64 assembly parser & instruction emitter for loki/asm.
package loki_asm

import "core:strconv"
import "core:strings"

MAX_ALIGN :: 4096
MAX_RESB  :: 16 * 1024 * 1024

// Assembles source into a two-section Program (.text RX + optional .data RW).
assemble_program :: proc(source: string, allocator := context.allocator) -> (prog: Program, err: string) {
	a := assembler_init(allocator)
	if !assemble_into(&a, source) {
		e := strings.clone(a.err, allocator)
		assembler_destroy(&a)
		return {}, e
	}
	// Verify every referenced label exists upfront.
	for fx in a.fixups {
		if !(fx.label in a.labels) {
			set_err(&a, fx.line, "undefined label: '%s'", fx.label)
			e := strings.clone(a.err, allocator)
			assembler_destroy(&a)
			return {}, e
		}
	}
	return Program{
		text      = a.text,
		data      = a.data,
		labels    = a.labels,
		fixups    = a.fixups,
		has_data  = a.has_data,
		allocator = allocator,
	}, ""
}

// Assembles single-section Intel-syntax x86-64 source into raw machine code bytes.
// Programs using `section .data` must use compile() / build_elf64_prog() / build_pe64_prog().
assemble :: proc(source: string, allocator := context.allocator) -> (code: []u8, err: string) {
	prog, perr := assemble_program(source, context.temp_allocator)
	if perr != "" {
		return nil, strings.clone(perr, allocator)
	}
	if prog.has_data {
		return nil, strings.clone("section .data requires compile(), elf64_src(), or pe64_src() (plain assemble() produces a single read-execute buffer)", allocator)
	}
	return program_resolve_text(&prog, 0, 0, allocator)
}

// Appends assembled instructions from `source` into an existing Assembler.
assemble_into :: proc(a: ^Assembler, source: string) -> bool {
	rest := source
	lineno := 0
	for raw_line in strings.split_lines_iterator(&rest) {
		lineno += 1
		line := strip_comment(raw_line)
		if len(line) == 0 do continue

		// Optional label prefix (may be followed by an instruction on the same line)
		for {
			lbl, after, has_lbl := split_label(line)
			if !has_lbl do break
			if _, exists := a.labels[lbl]; exists {
				set_err(a, lineno, "duplicate label '%s'", lbl)
				return false
			}
			a.labels[strings.clone(lbl, a.text.allocator)] = Label_Def{
				section = a.section,
				offset  = len(cur_buf(a)^),
			}
			line = strings.trim_space(after)
			if len(line) == 0 do break
		}
		if len(line) == 0 do continue

		op_raw, arg_str := split_op(line)
		op := strings.to_lower(op_raw, context.temp_allocator)
		args := split_args(arg_str, context.temp_allocator)

		if !emit_instruction(a, op, args, line, lineno) do return false
	}
	return a.err == ""
}

// ---------------------------------------------------------------------------
// Lexing / literal helpers
// ---------------------------------------------------------------------------

@(private)
strip_comment :: proc(line: string) -> string {
	in_str := false
	in_chr := false
	escaped := false
	for i := 0; i < len(line); i += 1 {
		ch := line[i]
		if escaped {
			escaped = false
			continue
		}
		if ch == '\\' && (in_str || in_chr) {
			escaped = true
			continue
		}
		if ch == '"' && !in_chr {
			in_str = !in_str
		} else if ch == '\'' && !in_str {
			in_chr = !in_chr
		} else if ch == ';' && !in_str && !in_chr {
			return strings.trim_space(line[:i])
		}
	}
	return strings.trim_space(line)
}

@(private)
is_ident_start :: proc(c: u8) -> bool {
	return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_' || c == '.'
}

@(private)
is_ident_char :: proc(c: u8) -> bool {
	return is_ident_start(c) || (c >= '0' && c <= '9')
}

@(private)
split_label :: proc(line: string) -> (label, rest: string, ok: bool) {
	if len(line) == 0 || !is_ident_start(line[0]) do return "", line, false
	i := 1
	for i < len(line) && is_ident_char(line[i]) do i += 1
	if i < len(line) && line[i] == ':' {
		return line[:i], line[i + 1:], true
	}
	return "", line, false
}

@(private)
split_op :: proc(line: string) -> (op, rest: string) {
	i := 0
	for i < len(line) && line[i] != ' ' && line[i] != '\t' do i += 1
	if i >= len(line) do return line, ""
	return line[:i], strings.trim_space(line[i + 1:])
}

@(private)
split_args :: proc(s: string, allocator := context.temp_allocator) -> []string {
	if len(s) == 0 do return nil
	out := make([dynamic]string, allocator)
	in_str := false
	in_chr := false
	escaped := false
	start := 0
	for i := 0; i < len(s); i += 1 {
		ch := s[i]
		if escaped {
			escaped = false
			continue
		}
		if ch == '\\' && (in_str || in_chr) {
			escaped = true
			continue
		}
		if ch == '"' && !in_chr {
			in_str = !in_str
		} else if ch == '\'' && !in_str {
			in_chr = !in_chr
		} else if ch == ',' && !in_str && !in_chr {
			append(&out, strings.trim_space(s[start:i]))
			start = i + 1
		}
	}
	tail := strings.trim_space(s[start:])
	if len(tail) > 0 || len(out) > 0 {
		append(&out, tail)
	}
	return out[:]
}

@(private)
parse_string_lit :: proc(token: string, a: ^Assembler, line: int) -> ([]u8, bool) {
	if len(token) < 2 || token[0] != '"' || token[len(token) - 1] != '"' {
		set_err(a, line, "invalid string literal: %s", token)
		return nil, false
	}
	out := make([dynamic]u8, context.temp_allocator)
	i := 1
	end := len(token) - 1
	for i < end {
		ch := token[i]
		if ch == '\\' {
			i += 1
			if i >= end {
				set_err(a, line, "unterminated escape in %s", token)
				return nil, false
			}
			switch token[i] {
			case 'n':  append(&out, 0x0A)
			case 'r':  append(&out, 0x0D)
			case 't':  append(&out, 0x09)
			case '0':  append(&out, 0x00)
			case '\\': append(&out, 0x5C)
			case '"':  append(&out, 0x22)
			case '\'': append(&out, 0x27)
			case:
				set_err(a, line, "invalid escape sequence '\\%c' in %s", token[i], token)
				return nil, false
			}
		} else {
			append(&out, ch)
		}
		i += 1
	}
	return out[:], true
}

// Parses a signed 64-bit integer literal without silent wrap-around on overflow.
@(private)
parse_int_lit :: proc(raw: string) -> (i64, bool) {
	s := strings.trim_space(raw)
	if len(s) == 0 do return 0, false
	// Character literal: 'A' or '\n'
	if len(s) >= 3 && s[0] == '\'' && s[len(s) - 1] == '\'' {
		inner := s[1 : len(s) - 1]
		if len(inner) == 1 do return i64(inner[0]), true
		if len(inner) == 2 && inner[0] == '\\' {
			switch inner[1] {
			case 'n':  return 0x0A, true
			case 'r':  return 0x0D, true
			case 't':  return 0x09, true
			case '0':  return 0x00, true
			case '\\': return 0x5C, true
			case '\'': return 0x27, true
			}
		}
		return 0, false
	}
	neg := false
	if s[0] == '-' {
		neg = true
		s = strings.trim_space(s[1:])
	} else if s[0] == '+' {
		s = strings.trim_space(s[1:])
	}
	if len(s) == 0 do return 0, false
	uval, ok := strconv.parse_u64(s)
	if !ok do return 0, false
	if neg {
		if uval > 0x8000000000000000 do return 0, false
		if uval == 0x8000000000000000 do return min(i64), true
		return -i64(uval), true
	}
	if uval > 0x7FFFFFFFFFFFFFFF do return 0, false
	return i64(uval), true
}

// Parses a 64-bit literal: unsigned [0 .. 2^64-1] or signed [-2^63 .. -1].
@(private)
parse_u64_lit :: proc(raw: string) -> (u64, bool) {
	s := strings.trim_space(raw)
	if len(s) == 0 do return 0, false
	if s[0] == '-' {
		v, ok := parse_int_lit(s)
		return u64(v), ok
	}
	if s[0] == '\'' {
		v, ok := parse_int_lit(s)
		return u64(v), ok
	}
	if s[0] == '+' do s = strings.trim_space(s[1:])
	return strconv.parse_u64(s)
}

@(private)
imm_fits_size :: proc(imm: i64, sz: int) -> bool {
	switch sz {
	case 1: return imm >= -128 && imm <= 255
	case 2: return imm >= -32768 && imm <= 65535
	case 4: return imm >= -2147483648 && imm <= 4294967295
	case 8: return imm >= -2147483648 && imm <= 2147483647
	}
	return false
}

@(private)
is_float_lit :: proc(s: string) -> bool {
	if strings.has_prefix(s, "0x") || strings.has_prefix(s, "0X") ||
	   strings.has_prefix(s, "-0x") || strings.has_prefix(s, "-0X") ||
	   strings.has_prefix(s, "0b") || strings.has_prefix(s, "0B") {
		return false
	}
	for ch in transmute([]u8)s {
		if ch == '.' || ch == 'e' || ch == 'E' do return true
	}
	return false
}

// ---------------------------------------------------------------------------
// Memory operand parsing: [base + index*scale ± disp] or [rip + label]
// Optional size prefix: byte/word/dword/qword/xmmword [ptr] [...]
// ---------------------------------------------------------------------------

@(private)
is_mem_operand :: proc(raw: string) -> bool {
	s := strings.trim_space(raw)
	return strings.index_byte(s, '[') >= 0 && strings.has_suffix(s, "]")
}

@(private)
check_mem_size :: proc(a: ^Assembler, m: Mem, expected: Mem_Size, op: string, line: int) -> bool {
	if m.size != .Auto && m.size != expected {
		set_err(a, line, "%s memory operand size mismatch (expected %d-byte operand, got %d-byte)", op, int(expected), int(m.size))
		return false
	}
	return true
}

@(private)
mem_size_from_bytes :: proc(sz: int) -> Mem_Size {
	switch sz {
	case 1:  return .Byte
	case 2:  return .Word
	case 4:  return .Dword
	case 8:  return .Qword
	case 16: return .Xmm
	}
	return .Auto
}

@(private)
parse_mem_operand :: proc(raw: string, a: ^Assembler, line: int) -> (Mem, bool) {
	s := strings.trim_space(raw)
	lb := strings.index_byte(s, '[')
	if lb < 0 || !strings.has_suffix(s, "]") {
		set_err(a, line, "invalid memory operand: '%s'", raw)
		return {}, false
	}
	m := Mem{size = .Auto}
	prefix := strings.to_lower(strings.trim_space(s[:lb]), context.temp_allocator)
	if len(prefix) > 0 {
		fields := strings.fields(prefix, context.temp_allocator)
		if len(fields) > 2 || (len(fields) == 2 && fields[1] != "ptr") {
			set_err(a, line, "invalid memory size prefix '%s' in '%s'", prefix, raw)
			return {}, false
		}
		switch fields[0] {
		case "byte":  m.size = .Byte
		case "word":  m.size = .Word
		case "dword": m.size = .Dword
		case "qword": m.size = .Qword
		case "xmmword", "oword": m.size = .Xmm
		case:
			set_err(a, line, "unknown memory size prefix '%s'", fields[0])
			return {}, false
		}
	}

	inner := strings.trim_space(s[lb + 1 : len(s) - 1])
	if len(inner) == 0 {
		set_err(a, line, "empty memory operand '%s'", raw)
		return {}, false
	}

	Term :: struct {
		sign: i64,
		text: string,
	}
	terms := make([dynamic]Term, context.temp_allocator)
	sign: i64 = 1
	start := 0
	for i := 0; i < len(inner); i += 1 {
		ch := inner[i]
		if ch == '+' || ch == '-' {
			part := strings.trim_space(inner[start:i])
			if len(part) > 0 {
				append(&terms, Term{sign, part})
				sign = 1
			}
			if ch == '-' do sign = -sign
			start = i + 1
		}
	}
	tail := strings.trim_space(inner[start:])
	if len(tail) > 0 do append(&terms, Term{sign, tail})

	if len(terms) == 0 {
		set_err(a, line, "invalid memory operand '%s'", raw)
		return {}, false
	}

	// Check for RIP-relative: [rip + label]
	if strings.to_lower(terms[0].text, context.temp_allocator) == "rip" && terms[0].sign == 1 {
		if len(terms) != 2 || terms[1].sign != 1 {
			set_err(a, line, "RIP-relative addressing must be [rip + label]: '%s'", raw)
			return {}, false
		}
		m.rip_rel = true
		m.label = terms[1].text
		return m, true
	}

	has_base := false
	for t in terms {
		low := strings.to_lower(t.text, context.temp_allocator)
		if star := strings.index_byte(low, '*'); star >= 0 {
			if t.sign < 0 {
				set_err(a, line, "scaled index cannot be subtracted in '%s'", raw)
				return {}, false
			}
			lhs := strings.trim_space(low[:star])
			rhs := strings.trim_space(low[star + 1:])
			idx_reg: Reg
			scale_val: i64
			ok_r, ok_s: bool
			if r, ok := parse_reg(lhs); ok && r.kind == .Gpr64 {
				idx_reg, ok_r = r, true
				scale_val, ok_s = parse_int_lit(rhs)
			} else if r2, ok2 := parse_reg(rhs); ok2 && r2.kind == .Gpr64 {
				idx_reg, ok_r = r2, true
				scale_val, ok_s = parse_int_lit(lhs)
			}
			if !ok_r || !ok_s || (scale_val != 1 && scale_val != 2 && scale_val != 4 && scale_val != 8) {
				set_err(a, line, "invalid scaled index '%s' in '%s'", t.text, raw)
				return {}, false
			}
			if m.has_index {
				set_err(a, line, "duplicate index register in '%s'", raw)
				return {}, false
			}
			m.has_index = true
			m.index = idx_reg.id
			m.scale = u8(scale_val)
		} else if r, ok := parse_reg(low); ok {
			if r.kind != .Gpr64 {
				set_err(a, line, "memory address register must be 64-bit GPR: '%s'", t.text)
				return {}, false
			}
			if t.sign < 0 {
				set_err(a, line, "register cannot be subtracted in memory operand: '%s'", raw)
				return {}, false
			}
			if !has_base {
				has_base = true
				m.base = r.id
			} else if !m.has_index {
				m.has_index = true
				m.index = r.id
				m.scale = 1
			} else {
				set_err(a, line, "too many registers in memory operand: '%s'", raw)
				return {}, false
			}
		} else if imm, ok := parse_int_lit(t.text); ok {
			m.disp += t.sign * imm
		} else {
			set_err(a, line, "invalid memory operand term '%s' in '%s'", t.text, raw)
			return {}, false
		}
	}

	if !has_base {
		set_err(a, line, "memory operand requires a base register: '%s'", raw)
		return {}, false
	}
	return m, true
}

// ---------------------------------------------------------------------------
// Main instruction dispatcher
// ---------------------------------------------------------------------------

@(private)
need_args :: proc(a: ^Assembler, args: []string, n: int, op: string, line: int) -> bool {
	if len(args) != n {
		set_err(a, line, "'%s' expects %d operand(s), got %d", op, n, len(args))
		return false
	}
	return true
}

@(private)
emit_instruction :: proc(a: ^Assembler, op: string, args: []string, full_line: string, line: int) -> bool {
	// --- Section directives ---
	if op == "section" {
		if !need_args(a, args, 1, "section", line) do return false
		sec := strings.to_lower(args[0], context.temp_allocator)
		switch sec {
		case ".text", "text":
			a.section = .Text
			return true
		case ".data", "data":
			a.section = .Data
			a.has_data = true
			return true
		case:
			set_err(a, line, "unknown section '%s' (supported: .text, .data)", args[0])
			return false
		}
	}
	if op == ".text" {
		if !need_args(a, args, 0, ".text", line) do return false
		a.section = .Text
		return true
	}
	if op == ".data" {
		if !need_args(a, args, 0, ".data", line) do return false
		a.section = .Data
		a.has_data = true
		return true
	}

	// --- Data & layout directives (allowed in both .text and .data) ---
	switch op {
	case "db":
		if len(args) == 0 { set_err(a, line, "db requires at least 1 operand"); return false }
		for item in args {
			if len(item) >= 2 && item[0] == '"' && item[len(item) - 1] == '"' {
				bs, ok := parse_string_lit(item, a, line)
				if !ok do return false
				append(cur_buf(a), ..bs)
			} else {
				val, ok := parse_int_lit(item)
				if !ok || val < -128 || val > 255 {
					set_err(a, line, "db value out of byte range: '%s'", item)
					return false
				}
				emit_u8(a, u8(val & 0xFF))
			}
		}
		return true

	case "dw":
		if len(args) == 0 { set_err(a, line, "dw requires at least 1 operand"); return false }
		for item in args {
			val, ok := parse_int_lit(item)
			if !ok || val < -32768 || val > 65535 {
				set_err(a, line, "dw value out of 16-bit range: '%s'", item)
				return false
			}
			emit_u16(a, u16(val & 0xFFFF))
		}
		return true

	case "dd":
		if len(args) == 0 { set_err(a, line, "dd requires at least 1 operand"); return false }
		for item in args {
			if is_float_lit(item) {
				fv, ok := strconv.parse_f32(item)
				if !ok {
					set_err(a, line, "invalid float32 literal: '%s'", item)
					return false
				}
				emit_u32(a, transmute(u32)fv)
			} else {
				val, ok := parse_int_lit(item)
				if !ok || val < -2147483648 || val > 4294967295 {
					set_err(a, line, "dd value out of 32-bit range: '%s'", item)
					return false
				}
				emit_u32(a, u32(val & 0xFFFFFFFF))
			}
		}
		return true

	case "dq":
		if len(args) == 0 { set_err(a, line, "dq requires at least 1 operand"); return false }
		for item in args {
			if is_float_lit(item) {
				fv, ok := strconv.parse_f64(item)
				if !ok {
					set_err(a, line, "invalid float64 literal: '%s'", item)
					return false
				}
				emit_u64(a, transmute(u64)fv)
			} else {
				uval, ok := parse_u64_lit(item)
				if !ok {
					set_err(a, line, "dq value out of 64-bit range: '%s'", item)
					return false
				}
				emit_u64(a, uval)
			}
		}
		return true

	case "resb":
		if !need_args(a, args, 1, op, line) do return false
		n, ok := parse_int_lit(args[0])
		if !ok || n < 0 || n > MAX_RESB {
			set_err(a, line, "invalid resb count: '%s'", args[0])
			return false
		}
		for _ in 0 ..< int(n) do emit_u8(a, 0)
		return true

	case "align":
		if len(args) < 1 || len(args) > 2 {
			set_err(a, line, "align expects 1 or 2 operands")
			return false
		}
		al, ok := parse_int_lit(args[0])
		if !ok || al <= 0 || al > MAX_ALIGN || (al & (al - 1)) != 0 {
			set_err(a, line, "align value must be a power of 2 in 1..%d: '%s'", MAX_ALIGN, args[0])
			return false
		}
		pad_byte: u8 = 0x00
		if len(args) == 2 {
			pb, pok := parse_int_lit(args[1])
			if !pok || pb < 0 || pb > 255 {
				set_err(a, line, "invalid align pad byte: '%s'", args[1])
				return false
			}
			pad_byte = u8(pb)
		}
		buf := cur_buf(a)
		for (len(buf^) % int(al)) != 0 do emit_u8(a, pad_byte)
		return true
	}

	// Executable instructions are only allowed in .text.
	if a.section == .Data {
		set_err(a, line, "instruction '%s' is not allowed inside section .data (switch back with section .text)", op)
		return false
	}

	// --- Zero-operand instructions ---
	switch op {
	case "ret":
		if !need_args(a, args, 0, op, line) do return false
		emit_u8(a, 0xC3)
		return true
	case "nop":
		if !need_args(a, args, 0, op, line) do return false
		emit_u8(a, 0x90)
		return true
	case "syscall":
		if !need_args(a, args, 0, op, line) do return false
		emit_bytes(a, 0x0F, 0x05)
		return true
	case "cqo":
		if !need_args(a, args, 0, op, line) do return false
		emit_bytes(a, 0x48, 0x99)
		return true
	case "cdq":
		if !need_args(a, args, 0, op, line) do return false
		emit_u8(a, 0x99)
		return true
	case "int3":
		if !need_args(a, args, 0, op, line) do return false
		emit_u8(a, 0xCC)
		return true
	case "ud2":
		if !need_args(a, args, 0, op, line) do return false
		emit_bytes(a, 0x0F, 0x0B)
		return true

	// --- Stack ---
	case "push":
		if !need_args(a, args, 1, op, line) do return false
		low := strings.to_lower(args[0], context.temp_allocator)
		if r, ok := parse_reg(low); ok {
			if r.kind != .Gpr64 {
				set_err(a, line, "push requires a 64-bit GPR: '%s'", args[0])
				return false
			}
			if r.id >= 8 do emit_u8(a, 0x41)
			emit_u8(a, 0x50 + (r.id & 7))
			return true
		}
		if imm, ok := parse_int_lit(args[0]); ok {
			if imm >= -128 && imm <= 127 {
				emit_bytes(a, 0x6A, u8(i8(imm)))
				return true
			}
			if imm >= -2147483648 && imm <= 2147483647 {
				emit_u8(a, 0x68)
				emit_i32(a, i32(imm))
				return true
			}
		}
		set_err(a, line, "invalid push operand: '%s'", args[0])
		return false

	case "pop":
		if !need_args(a, args, 1, op, line) do return false
		low := strings.to_lower(args[0], context.temp_allocator)
		r, ok := parse_reg(low)
		if !ok || r.kind != .Gpr64 {
			set_err(a, line, "pop requires a 64-bit GPR: '%s'", args[0])
			return false
		}
		if r.id >= 8 do emit_u8(a, 0x41)
		emit_u8(a, 0x58 + (r.id & 7))
		return true

	// --- Data movement ---
	case "mov":    return emit_mov(a, args, line)
	case "lea":    return emit_lea(a, args, line)
	case "movzx":  return emit_movx(a, args, false, line)
	case "movsx":  return emit_movx(a, args, true, line)
	case "movsxd": return emit_movsxd(a, args, line)

	// --- Integer ALU ---
	case "add", "or", "and", "sub", "xor", "cmp":
		return emit_alu(a, op, args, line)
	case "test":
		return emit_test(a, args, line)
	case "neg", "not", "inc", "dec":
		return emit_unary(a, op, args, line)
	case "imul":
		return emit_imul(a, args, line)
	case "idiv":
		return emit_div(a, args, true, line)
	case "div":
		return emit_div(a, args, false, line)
	case "shl", "sal", "shr", "sar":
		return emit_shift(a, op, args, line)

	// --- Jumps & calls ---
	case "jmp":
		return emit_jmp_call(a, args, false, line)
	case "call":
		return emit_jmp_call(a, args, true, line)

	// --- SSE2 moves, arithmetic, comparisons, & conversions ---
	case "movsd":     return emit_sse_mov(a, args, 0xF2, .Qword, "movsd", line)
	case "movss":     return emit_sse_mov(a, args, 0xF3, .Dword, "movss", line)
	case "movapd":    return emit_sse_mov_packed(a, args, 0x66, 0x28, 0x29, "movapd", line)
	case "movupd":    return emit_sse_mov_packed(a, args, 0x66, 0x10, 0x11, "movupd", line)
	case "movq":      return emit_movqd(a, args, true, line)
	case "movd":      return emit_movqd(a, args, false, line)
	case "addsd":     return emit_sse_binop(a, args, 0xF2, 0x58, .Qword, "addsd", line)
	case "mulsd":     return emit_sse_binop(a, args, 0xF2, 0x59, .Qword, "mulsd", line)
	case "subsd":     return emit_sse_binop(a, args, 0xF2, 0x5C, .Qword, "subsd", line)
	case "minsd":     return emit_sse_binop(a, args, 0xF2, 0x5D, .Qword, "minsd", line)
	case "divsd":     return emit_sse_binop(a, args, 0xF2, 0x5E, .Qword, "divsd", line)
	case "maxsd":     return emit_sse_binop(a, args, 0xF2, 0x5F, .Qword, "maxsd", line)
	case "sqrtsd":    return emit_sse_binop(a, args, 0xF2, 0x51, .Qword, "sqrtsd", line)
	case "addss":     return emit_sse_binop(a, args, 0xF3, 0x58, .Dword, "addss", line)
	case "mulss":     return emit_sse_binop(a, args, 0xF3, 0x59, .Dword, "mulss", line)
	case "subss":     return emit_sse_binop(a, args, 0xF3, 0x5C, .Dword, "subss", line)
	case "minss":     return emit_sse_binop(a, args, 0xF3, 0x5D, .Dword, "minss", line)
	case "divss":     return emit_sse_binop(a, args, 0xF3, 0x5E, .Dword, "divss", line)
	case "maxss":     return emit_sse_binop(a, args, 0xF3, 0x5F, .Dword, "maxss", line)
	case "sqrtss":    return emit_sse_binop(a, args, 0xF3, 0x51, .Dword, "sqrtss", line)
	case "ucomisd":   return emit_sse_binop(a, args, 0x66, 0x2E, .Qword, "ucomisd", line)
	case "comisd":    return emit_sse_binop(a, args, 0x66, 0x2F, .Qword, "comisd", line)
	case "ucomiss":   return emit_sse_binop(a, args, 0x00, 0x2E, .Dword, "ucomiss", line)
	case "comiss":    return emit_sse_binop(a, args, 0x00, 0x2F, .Dword, "comiss", line)
	case "xorpd":     return emit_sse_binop(a, args, 0x66, 0x57, .Xmm, "xorpd", line)
	case "andpd":     return emit_sse_binop(a, args, 0x66, 0x54, .Xmm, "andpd", line)
	case "orpd":      return emit_sse_binop(a, args, 0x66, 0x56, .Xmm, "orpd", line)
	case "xorps":     return emit_sse_binop(a, args, 0x00, 0x57, .Xmm, "xorps", line)
	case "andps":     return emit_sse_binop(a, args, 0x00, 0x54, .Xmm, "andps", line)
	case "orps":      return emit_sse_binop(a, args, 0x00, 0x56, .Xmm, "orps", line)
	case "cvtsi2sd":  return emit_cvtsi2fp(a, args, 0xF2, "cvtsi2sd", line)
	case "cvtsi2ss":  return emit_cvtsi2fp(a, args, 0xF3, "cvtsi2ss", line)
	case "cvtsd2si":  return emit_cvtfp2si(a, args, 0xF2, 0x2D, .Qword, "cvtsd2si", line)
	case "cvttsd2si": return emit_cvtfp2si(a, args, 0xF2, 0x2C, .Qword, "cvttsd2si", line)
	case "cvtss2si":  return emit_cvtfp2si(a, args, 0xF3, 0x2D, .Dword, "cvtss2si", line)
	case "cvttss2si": return emit_cvtfp2si(a, args, 0xF3, 0x2C, .Dword, "cvttss2si", line)
	case "cvtsd2ss":  return emit_sse_binop(a, args, 0xF2, 0x5A, .Qword, "cvtsd2ss", line)
	case "cvtss2sd":  return emit_sse_binop(a, args, 0xF3, 0x5A, .Dword, "cvtss2sd", line)
	}

	// Conditional jumps (jcc), setcc, cmovcc
	if cc, ok := cond_code_jcc(op); ok {
		if !need_args(a, args, 1, op, line) do return false
		emit_bytes(a, 0x0F, 0x80 | cc)
		append(&a.fixups, Fixup{
			section      = a.section,
			patch_offset = len(cur_buf(a)^),
			label        = strings.clone(args[0], a.text.allocator),
			line         = line,
		})
		emit_i32(a, 0)
		return true
	}
	if strings.has_prefix(op, "set") {
		if cc, ok := cond_code_suffix(op[3:]); ok {
			return emit_setcc(a, args, cc, op, line)
		}
	}
	if strings.has_prefix(op, "cmov") {
		if cc, ok := cond_code_suffix(op[4:]); ok {
			return emit_cmovcc(a, args, cc, op, line)
		}
	}

	set_err(a, line, "unknown instruction '%s'", full_line)
	return false
}

// ---------------------------------------------------------------------------
// Condition code tables
// ---------------------------------------------------------------------------

@(private)
cond_code_suffix :: proc(s: string) -> (u8, bool) {
	switch s {
	case "o":              return 0x0, true
	case "no":             return 0x1, true
	case "b", "c", "nae":  return 0x2, true
	case "ae", "nc", "nb": return 0x3, true
	case "e", "z":         return 0x4, true
	case "ne", "nz":       return 0x5, true
	case "be", "na":       return 0x6, true
	case "a", "nbe":       return 0x7, true
	case "s":              return 0x8, true
	case "ns":             return 0x9, true
	case "p", "pe":        return 0xA, true
	case "np", "po":       return 0xB, true
	case "l", "nge":       return 0xC, true
	case "ge", "nl":       return 0xD, true
	case "le", "ng":       return 0xE, true
	case "g", "nle":       return 0xF, true
	}
	return 0, false
}

@(private)
cond_code_jcc :: proc(op: string) -> (u8, bool) {
	if len(op) < 2 || op[0] != 'j' do return 0, false
	return cond_code_suffix(op[1:])
}

// ---------------------------------------------------------------------------
// Specific instruction emitters
// ---------------------------------------------------------------------------

@(private)
emit_mov :: proc(a: ^Assembler, args: []string, line: int) -> bool {
	if !need_args(a, args, 2, "mov", line) do return false
	d_raw, s_raw := args[0], args[1]
	d_mem, s_mem := is_mem_operand(d_raw), is_mem_operand(s_raw)
	if d_mem && s_mem {
		set_err(a, line, "memory-to-memory mov not supported")
		return false
	}

	if d_mem {
		m, mok := parse_mem_operand(d_raw, a, line)
		if !mok do return false
		s_low := strings.to_lower(s_raw, context.temp_allocator)
		if sr, ok := parse_reg(s_low); ok && reg_is_gpr(sr) {
			sz := reg_bytes(sr)
			if !check_mem_size(a, m, mem_size_from_bytes(sz), "mov", line) do return false
			if !emit_prefix_rm(a, sz, sr, m, line) do return false
			emit_u8(a, 0x88 if sz == 1 else 0x89)
			return emit_mem_modrm(a, sr.id, m, 0, line)
		}
		imm, iok := parse_int_lit(s_raw)
		if !iok {
			set_err(a, line, "invalid mov source operand: '%s'", s_raw)
			return false
		}
		sz := int(m.size) if m.size != .Auto else 8
		if sz != 1 && sz != 2 && sz != 4 && sz != 8 {
			set_err(a, line, "unsupported memory size for mov")
			return false
		}
		if !imm_fits_size(imm, sz) {
			set_err(a, line, "mov immediate out of %d-bit range: '%s'", sz * 8, s_raw)
			return false
		}
		if !emit_prefix_rm(a, sz, {}, m, line) do return false
		emit_u8(a, 0xC6 if sz == 1 else 0xC7)
		imm_bytes := 4 if sz == 8 else sz
		if !emit_mem_modrm(a, 0, m, imm_bytes, line) do return false
		switch sz {
		case 1:    emit_u8(a, u8(imm & 0xFF))
		case 2:    emit_u16(a, u16(imm & 0xFFFF))
		case 4, 8: emit_u32(a, u32(imm & 0xFFFFFFFF))
		}
		return true
	}

	d_low := strings.to_lower(d_raw, context.temp_allocator)
	dr, dok := parse_reg(d_low)
	if !dok || !reg_is_gpr(dr) {
		set_err(a, line, "invalid mov destination: '%s'", d_raw)
		return false
	}
	sz := reg_bytes(dr)

	if s_mem {
		m, mok := parse_mem_operand(s_raw, a, line)
		if !mok do return false
		if !check_mem_size(a, m, mem_size_from_bytes(sz), "mov", line) do return false
		if !emit_prefix_rm(a, sz, dr, m, line) do return false
		emit_u8(a, 0x8A if sz == 1 else 0x8B)
		return emit_mem_modrm(a, dr.id, m, 0, line)
	}

	s_low := strings.to_lower(s_raw, context.temp_allocator)
	if sr, sok := parse_reg(s_low); sok && reg_is_gpr(sr) {
		if reg_bytes(sr) != sz {
			set_err(a, line, "mov register size mismatch: '%s', '%s'", d_raw, s_raw)
			return false
		}
		if !emit_prefix_rr(a, sz, sr, dr, line) do return false
		emit_u8(a, 0x88 if sz == 1 else 0x89)
		emit_u8(a, modrm_rr(sr.id, dr.id))
		return true
	}

	// Immediate to register
	switch sz {
	case 8:
		uval, ok := parse_u64_lit(s_raw)
		if !ok { set_err(a, line, "invalid 64-bit immediate: '%s'", s_raw); return false }
		emit_u8(a, rex_byte(true, 0, 0, dr.id))
		emit_u8(a, 0xB8 + (dr.id & 7))
		emit_u64(a, uval)
	case 4:
		val, ok := parse_int_lit(s_raw)
		if !ok || !imm_fits_size(val, 4) {
			set_err(a, line, "invalid 32-bit immediate: '%s'", s_raw); return false
		}
		if !emit_rex_if_needed(a, false, 0, 0, dr.id, false, false, line) do return false
		emit_u8(a, 0xB8 + (dr.id & 7))
		emit_u32(a, u32(val & 0xFFFFFFFF))
	case 2:
		val, ok := parse_int_lit(s_raw)
		if !ok || !imm_fits_size(val, 2) {
			set_err(a, line, "invalid 16-bit immediate: '%s'", s_raw); return false
		}
		emit_u8(a, 0x66)
		if !emit_rex_if_needed(a, false, 0, 0, dr.id, false, false, line) do return false
		emit_u8(a, 0xB8 + (dr.id & 7))
		emit_u16(a, u16(val & 0xFFFF))
	case 1:
		val, ok := parse_int_lit(s_raw)
		if !ok || !imm_fits_size(val, 1) {
			set_err(a, line, "invalid 8-bit immediate: '%s'", s_raw); return false
		}
		if !emit_rex_if_needed(a, false, 0, 0, dr.id, dr.needs_rex, dr.high_byte, line) do return false
		emit_u8(a, 0xB0 + (dr.id & 7))
		emit_u8(a, u8(val & 0xFF))
	}
	return true
}

@(private)
emit_lea :: proc(a: ^Assembler, args: []string, line: int) -> bool {
	if !need_args(a, args, 2, "lea", line) do return false
	d_low := strings.to_lower(args[0], context.temp_allocator)
	dr, dok := parse_reg(d_low)
	if !dok || (dr.kind != .Gpr64 && dr.kind != .Gpr32) || !is_mem_operand(args[1]) {
		set_err(a, line, "lea requires 32/64-bit register destination and memory source")
		return false
	}
	m, mok := parse_mem_operand(args[1], a, line)
	if !mok do return false
	sz := reg_bytes(dr)
	if !emit_prefix_rm(a, sz, dr, m, line) do return false
	emit_u8(a, 0x8D)
	return emit_mem_modrm(a, dr.id, m, 0, line)
}

@(private)
emit_movx :: proc(a: ^Assembler, args: []string, sign_ext: bool, line: int) -> bool {
	op := "movsx" if sign_ext else "movzx"
	if !need_args(a, args, 2, op, line) do return false
	dr, dok := parse_reg(strings.to_lower(args[0], context.temp_allocator))
	if !dok || (dr.kind != .Gpr16 && dr.kind != .Gpr32 && dr.kind != .Gpr64) {
		set_err(a, line, "%s destination must be 16/32/64-bit GPR", op)
		return false
	}
	dsz := reg_bytes(dr)
	if is_mem_operand(args[1]) {
		m, mok := parse_mem_operand(args[1], a, line)
		if !mok do return false
		ssz := int(m.size)
		if ssz != 1 && ssz != 2 {
			set_err(a, line, "%s memory source requires 'byte' or 'word' size prefix", op)
			return false
		}
		if ssz >= dsz {
			set_err(a, line, "%s source must be narrower than destination", op)
			return false
		}
		if !emit_prefix_rm(a, dsz, dr, m, line) do return false
		op2: u8 = (0xBE if ssz == 1 else 0xBF) if sign_ext else (0xB6 if ssz == 1 else 0xB7)
		emit_bytes(a, 0x0F, op2)
		return emit_mem_modrm(a, dr.id, m, 0, line)
	}
	sr, sok := parse_reg(strings.to_lower(args[1], context.temp_allocator))
	if !sok || (sr.kind != .Gpr8 && sr.kind != .Gpr16) {
		set_err(a, line, "%s source must be 8-bit or 16-bit register/memory", op)
		return false
	}
	ssz := reg_bytes(sr)
	if ssz >= dsz {
		set_err(a, line, "%s source must be narrower than destination", op)
		return false
	}
	if !emit_prefix_rr(a, dsz, dr, sr, line) do return false
	op2: u8 = (0xBE if ssz == 1 else 0xBF) if sign_ext else (0xB6 if ssz == 1 else 0xB7)
	emit_bytes(a, 0x0F, op2, modrm_rr(dr.id, sr.id))
	return true
}

@(private)
emit_movsxd :: proc(a: ^Assembler, args: []string, line: int) -> bool {
	if !need_args(a, args, 2, "movsxd", line) do return false
	dr, dok := parse_reg(strings.to_lower(args[0], context.temp_allocator))
	if !dok || dr.kind != .Gpr64 {
		set_err(a, line, "movsxd destination must be 64-bit GPR")
		return false
	}
	if is_mem_operand(args[1]) {
		m, mok := parse_mem_operand(args[1], a, line)
		if !mok do return false
		if !check_mem_size(a, m, .Dword, "movsxd", line) do return false
		if !emit_prefix_rm(a, 8, dr, m, line) do return false
		emit_u8(a, 0x63)
		return emit_mem_modrm(a, dr.id, m, 0, line)
	}
	sr, sok := parse_reg(strings.to_lower(args[1], context.temp_allocator))
	if !sok || sr.kind != .Gpr32 {
		set_err(a, line, "movsxd source must be 32-bit GPR or dword memory")
		return false
	}
	if !emit_prefix_rr(a, 8, dr, sr, line) do return false
	emit_bytes(a, 0x63, modrm_rr(dr.id, sr.id))
	return true
}

@(private)
alu_info :: proc(op: string) -> (rm_r_op: u8, ext: u8) {
	switch op {
	case "add": return 0x01, 0
	case "or":  return 0x09, 1
	case "and": return 0x21, 4
	case "sub": return 0x29, 5
	case "xor": return 0x31, 6
	case "cmp": return 0x39, 7
	}
	return 0, 0
}

@(private)
emit_alu :: proc(a: ^Assembler, op: string, args: []string, line: int) -> bool {
	if !need_args(a, args, 2, op, line) do return false
	base_op, ext := alu_info(op)
	d_raw, s_raw := args[0], args[1]
	d_mem, s_mem := is_mem_operand(d_raw), is_mem_operand(s_raw)
	if d_mem && s_mem {
		set_err(a, line, "memory-to-memory '%s' not supported", op)
		return false
	}

	if d_mem {
		m, mok := parse_mem_operand(d_raw, a, line)
		if !mok do return false
		if sr, sok := parse_reg(strings.to_lower(s_raw, context.temp_allocator)); sok && reg_is_gpr(sr) {
			sz := reg_bytes(sr)
			if !check_mem_size(a, m, mem_size_from_bytes(sz), op, line) do return false
			if !emit_prefix_rm(a, sz, sr, m, line) do return false
			emit_u8(a, (base_op - 1) if sz == 1 else base_op)
			return emit_mem_modrm(a, sr.id, m, 0, line)
		}
		imm, iok := parse_int_lit(s_raw)
		if !iok { set_err(a, line, "invalid %s immediate: '%s'", op, s_raw); return false }
		sz := int(m.size) if m.size != .Auto else 8
		if sz != 1 && sz != 2 && sz != 4 && sz != 8 {
			set_err(a, line, "unsupported memory size for %s", op)
			return false
		}
		return emit_alu_imm_mem(a, op, ext, sz, m, imm, line)
	}

	dr, dok := parse_reg(strings.to_lower(d_raw, context.temp_allocator))
	if !dok || !reg_is_gpr(dr) {
		set_err(a, line, "invalid %s destination: '%s'", op, d_raw)
		return false
	}
	sz := reg_bytes(dr)

	if s_mem {
		m, mok := parse_mem_operand(s_raw, a, line)
		if !mok do return false
		if !check_mem_size(a, m, mem_size_from_bytes(sz), op, line) do return false
		if !emit_prefix_rm(a, sz, dr, m, line) do return false
		emit_u8(a, (base_op + 1) if sz == 1 else (base_op + 2))
		return emit_mem_modrm(a, dr.id, m, 0, line)
	}

	if sr, sok := parse_reg(strings.to_lower(s_raw, context.temp_allocator)); sok && reg_is_gpr(sr) {
		if reg_bytes(sr) != sz {
			set_err(a, line, "%s register size mismatch", op)
			return false
		}
		if !emit_prefix_rr(a, sz, sr, dr, line) do return false
		emit_u8(a, (base_op - 1) if sz == 1 else base_op)
		emit_u8(a, modrm_rr(sr.id, dr.id))
		return true
	}

	imm, iok := parse_int_lit(s_raw)
	if !iok {
		set_err(a, line, "invalid %s source: '%s'", op, s_raw)
		return false
	}
	return emit_alu_imm_reg(a, op, ext, sz, dr, imm, line)
}

@(private)
emit_alu_imm_reg :: proc(a: ^Assembler, op: string, ext: u8, sz: int, dr: Reg, imm: i64, line: int) -> bool {
	if !imm_fits_size(imm, sz) {
		set_err(a, line, "%s immediate out of range for %d-bit operand: %d", op, sz * 8, imm)
		return false
	}
	if sz == 1 {
		if !emit_rex_if_needed(a, false, 0, 0, dr.id, dr.needs_rex, dr.high_byte, line) do return false
		emit_bytes(a, 0x80, modrm_rr(ext, dr.id), u8(imm & 0xFF))
		return true
	}
	if sz == 2 do emit_u8(a, 0x66)
	if !emit_rex_if_needed(a, sz == 8, 0, 0, dr.id, false, false, line) do return false
	if imm >= -128 && imm <= 127 {
		emit_bytes(a, 0x83, modrm_rr(ext, dr.id), u8(i8(imm)))
		return true
	}
	if sz == 2 {
		emit_bytes(a, 0x81, modrm_rr(ext, dr.id))
		emit_u16(a, u16(imm & 0xFFFF))
		return true
	}
	emit_bytes(a, 0x81, modrm_rr(ext, dr.id))
	emit_u32(a, u32(imm & 0xFFFFFFFF))
	return true
}

@(private)
emit_alu_imm_mem :: proc(a: ^Assembler, op: string, ext: u8, sz: int, m: Mem, imm: i64, line: int) -> bool {
	if !imm_fits_size(imm, sz) {
		set_err(a, line, "%s immediate out of range for %d-bit memory operand: %d", op, sz * 8, imm)
		return false
	}
	if sz == 1 {
		if !emit_prefix_rm(a, 1, {}, m, line) do return false
		emit_u8(a, 0x80)
		if !emit_mem_modrm(a, ext, m, 1, line) do return false
		emit_u8(a, u8(imm & 0xFF))
		return true
	}
	if !emit_prefix_rm(a, sz, {}, m, line) do return false
	if imm >= -128 && imm <= 127 {
		emit_u8(a, 0x83)
		if !emit_mem_modrm(a, ext, m, 1, line) do return false
		emit_u8(a, u8(i8(imm)))
		return true
	}
	if sz == 2 {
		emit_u8(a, 0x81)
		if !emit_mem_modrm(a, ext, m, 2, line) do return false
		emit_u16(a, u16(imm & 0xFFFF))
		return true
	}
	emit_u8(a, 0x81)
	if !emit_mem_modrm(a, ext, m, 4, line) do return false
	emit_u32(a, u32(imm & 0xFFFFFFFF))
	return true
}

@(private)
emit_test :: proc(a: ^Assembler, args: []string, line: int) -> bool {
	if !need_args(a, args, 2, "test", line) do return false
	dr, dok := parse_reg(strings.to_lower(args[0], context.temp_allocator))
	if !dok || !reg_is_gpr(dr) {
		set_err(a, line, "test destination must be a GPR: '%s'", args[0])
		return false
	}
	sz := reg_bytes(dr)
	if sr, sok := parse_reg(strings.to_lower(args[1], context.temp_allocator)); sok && reg_is_gpr(sr) {
		if reg_bytes(sr) != sz { set_err(a, line, "test size mismatch"); return false }
		if !emit_prefix_rr(a, sz, sr, dr, line) do return false
		emit_u8(a, 0x84 if sz == 1 else 0x85)
		emit_u8(a, modrm_rr(sr.id, dr.id))
		return true
	}
	imm, iok := parse_int_lit(args[1])
	if !iok || !imm_fits_size(imm, sz) {
		set_err(a, line, "test immediate out of %d-bit range: '%s'", sz * 8, args[1])
		return false
	}
	if sz == 2 do emit_u8(a, 0x66)
	if !emit_rex_if_needed(a, sz == 8, 0, 0, dr.id, dr.needs_rex, dr.high_byte, line) do return false
	emit_bytes(a, 0xF6 if sz == 1 else 0xF7, modrm_rr(0, dr.id))
	switch sz {
	case 1:    emit_u8(a, u8(imm & 0xFF))
	case 2:    emit_u16(a, u16(imm & 0xFFFF))
	case 4, 8: emit_u32(a, u32(imm & 0xFFFFFFFF))
	}
	return true
}

@(private)
emit_unary :: proc(a: ^Assembler, op: string, args: []string, line: int) -> bool {
	if !need_args(a, args, 1, op, line) do return false
	op8, op64, ext: u8
	switch op {
	case "not": op8, op64, ext = 0xF6, 0xF7, 2
	case "neg": op8, op64, ext = 0xF6, 0xF7, 3
	case "inc": op8, op64, ext = 0xFE, 0xFF, 0
	case "dec": op8, op64, ext = 0xFE, 0xFF, 1
	}
	if is_mem_operand(args[0]) {
		m, mok := parse_mem_operand(args[0], a, line)
		if !mok do return false
		sz := int(m.size) if m.size != .Auto else 8
		if sz != 1 && sz != 2 && sz != 4 && sz != 8 {
			set_err(a, line, "unsupported memory size for %s", op)
			return false
		}
		if !emit_prefix_rm(a, sz, {}, m, line) do return false
		emit_u8(a, op8 if sz == 1 else op64)
		return emit_mem_modrm(a, ext, m, 0, line)
	}
	r, ok := parse_reg(strings.to_lower(args[0], context.temp_allocator))
	if !ok || !reg_is_gpr(r) {
		set_err(a, line, "%s requires a GPR or memory operand", op)
		return false
	}
	sz := reg_bytes(r)
	if sz == 2 do emit_u8(a, 0x66)
	if !emit_rex_if_needed(a, sz == 8, 0, 0, r.id, r.needs_rex, r.high_byte, line) do return false
	emit_bytes(a, op8 if sz == 1 else op64, modrm_rr(ext, r.id))
	return true
}

@(private)
emit_imul :: proc(a: ^Assembler, args: []string, line: int) -> bool {
	if len(args) != 2 && len(args) != 3 {
		set_err(a, line, "imul expects 2 or 3 operands")
		return false
	}
	dr, dok := parse_reg(strings.to_lower(args[0], context.temp_allocator))
	if !dok || (dr.kind != .Gpr16 && dr.kind != .Gpr32 && dr.kind != .Gpr64) {
		set_err(a, line, "imul destination must be 16/32/64-bit GPR")
		return false
	}
	sz := reg_bytes(dr)
	if len(args) == 2 {
		if is_mem_operand(args[1]) {
			m, mok := parse_mem_operand(args[1], a, line)
			if !mok do return false
			if !check_mem_size(a, m, mem_size_from_bytes(sz), "imul", line) do return false
			if !emit_prefix_rm(a, sz, dr, m, line) do return false
			emit_bytes(a, 0x0F, 0xAF)
			return emit_mem_modrm(a, dr.id, m, 0, line)
		}
		sr, sok := parse_reg(strings.to_lower(args[1], context.temp_allocator))
		if !sok || reg_bytes(sr) != sz {
			set_err(a, line, "imul source must match destination size")
			return false
		}
		if !emit_prefix_rr(a, sz, dr, sr, line) do return false
		emit_bytes(a, 0x0F, 0xAF, modrm_rr(dr.id, sr.id))
		return true
	}

	// 3-operand imul dst, src, imm
	imm, iok := parse_int_lit(args[2])
	if !iok || !imm_fits_size(imm, sz) {
		set_err(a, line, "imul immediate out of %d-bit range: '%s'", sz * 8, args[2])
		return false
	}
	sr, sok := parse_reg(strings.to_lower(args[1], context.temp_allocator))
	if !sok || reg_bytes(sr) != sz {
		set_err(a, line, "imul second operand must be a matching GPR")
		return false
	}
	if !emit_prefix_rr(a, sz, dr, sr, line) do return false
	if imm >= -128 && imm <= 127 {
		emit_bytes(a, 0x6B, modrm_rr(dr.id, sr.id), u8(i8(imm)))
	} else if sz == 2 {
		emit_bytes(a, 0x69, modrm_rr(dr.id, sr.id))
		emit_u16(a, u16(imm & 0xFFFF))
	} else {
		emit_bytes(a, 0x69, modrm_rr(dr.id, sr.id))
		emit_u32(a, u32(imm & 0xFFFFFFFF))
	}
	return true
}

@(private)
emit_div :: proc(a: ^Assembler, args: []string, signed: bool, line: int) -> bool {
	op := "idiv" if signed else "div"
	if !need_args(a, args, 1, op, line) do return false
	ext: u8 = 7 if signed else 6
	r, ok := parse_reg(strings.to_lower(args[0], context.temp_allocator))
	if !ok || !reg_is_gpr(r) {
		set_err(a, line, "%s requires a GPR operand", op)
		return false
	}
	sz := reg_bytes(r)
	if sz == 2 do emit_u8(a, 0x66)
	if !emit_rex_if_needed(a, sz == 8, 0, 0, r.id, r.needs_rex, r.high_byte, line) do return false
	emit_bytes(a, 0xF6 if sz == 1 else 0xF7, modrm_rr(ext, r.id))
	return true
}

@(private)
emit_shift :: proc(a: ^Assembler, op: string, args: []string, line: int) -> bool {
	if !need_args(a, args, 2, op, line) do return false
	ext: u8 = 4
	if op == "shr" do ext = 5
	else if op == "sar" do ext = 7
	dr, dok := parse_reg(strings.to_lower(args[0], context.temp_allocator))
	if !dok || !reg_is_gpr(dr) {
		set_err(a, line, "%s destination must be a GPR", op)
		return false
	}
	sz := reg_bytes(dr)
	if sz == 2 do emit_u8(a, 0x66)
	if !emit_rex_if_needed(a, sz == 8, 0, 0, dr.id, dr.needs_rex, dr.high_byte, line) do return false
	cnt := strings.to_lower(args[1], context.temp_allocator)
	if cnt == "cl" {
		emit_bytes(a, 0xD2 if sz == 1 else 0xD3, modrm_rr(ext, dr.id))
		return true
	}
	imm, iok := parse_int_lit(cnt)
	if !iok || imm < 0 || imm > 63 {
		set_err(a, line, "shift count out of 0..63 range: '%s'", args[1])
		return false
	}
	emit_bytes(a, 0xC0 if sz == 1 else 0xC1, modrm_rr(ext, dr.id), u8(imm))
	return true
}

@(private)
emit_jmp_call :: proc(a: ^Assembler, args: []string, is_call: bool, line: int) -> bool {
	op := "call" if is_call else "jmp"
	if !need_args(a, args, 1, op, line) do return false
	low := strings.to_lower(args[0], context.temp_allocator)
	if r, ok := parse_reg(low); ok {
		if r.kind != .Gpr64 {
			set_err(a, line, "indirect %s requires 64-bit GPR", op)
			return false
		}
		if r.id >= 8 do emit_u8(a, 0x41)
		emit_bytes(a, 0xFF, modrm_rr(2 if is_call else 4, r.id))
		return true
	}
	if is_mem_operand(args[0]) {
		m, mok := parse_mem_operand(args[0], a, line)
		if !mok do return false
		if !check_mem_size(a, m, .Qword, op, line) do return false
		if !emit_prefix_rm(a, 4, {}, m, line) do return false
		emit_u8(a, 0xFF)
		return emit_mem_modrm(a, 2 if is_call else 4, m, 0, line)
	}
	emit_u8(a, 0xE8 if is_call else 0xE9)
	append(&a.fixups, Fixup{
		section      = a.section,
		patch_offset = len(cur_buf(a)^),
		label        = strings.clone(args[0], a.text.allocator),
		line         = line,
	})
	emit_i32(a, 0)
	return true
}

@(private)
emit_setcc :: proc(a: ^Assembler, args: []string, cc: u8, op: string, line: int) -> bool {
	if !need_args(a, args, 1, op, line) do return false
	if is_mem_operand(args[0]) {
		m, mok := parse_mem_operand(args[0], a, line)
		if !mok do return false
		if !check_mem_size(a, m, .Byte, op, line) do return false
		if !emit_prefix_rm(a, 1, {}, m, line) do return false
		emit_bytes(a, 0x0F, 0x90 | cc)
		return emit_mem_modrm(a, 0, m, 0, line)
	}
	r, ok := parse_reg(strings.to_lower(args[0], context.temp_allocator))
	if !ok || r.kind != .Gpr8 {
		set_err(a, line, "%s requires an 8-bit register or byte memory operand: '%s'", op, args[0])
		return false
	}
	if !emit_rex_if_needed(a, false, 0, 0, r.id, r.needs_rex, r.high_byte, line) do return false
	emit_bytes(a, 0x0F, 0x90 | cc, modrm_rr(0, r.id))
	return true
}

@(private)
emit_cmovcc :: proc(a: ^Assembler, args: []string, cc: u8, op: string, line: int) -> bool {
	if !need_args(a, args, 2, op, line) do return false
	dr, dok := parse_reg(strings.to_lower(args[0], context.temp_allocator))
	if !dok || (dr.kind != .Gpr16 && dr.kind != .Gpr32 && dr.kind != .Gpr64) {
		set_err(a, line, "%s destination must be 16/32/64-bit GPR", op)
		return false
	}
	sz := reg_bytes(dr)
	if is_mem_operand(args[1]) {
		m, mok := parse_mem_operand(args[1], a, line)
		if !mok do return false
		if !check_mem_size(a, m, mem_size_from_bytes(sz), op, line) do return false
		if !emit_prefix_rm(a, sz, dr, m, line) do return false
		emit_bytes(a, 0x0F, 0x40 | cc)
		return emit_mem_modrm(a, dr.id, m, 0, line)
	}
	sr, sok := parse_reg(strings.to_lower(args[1], context.temp_allocator))
	if !sok || reg_bytes(sr) != sz {
		set_err(a, line, "%s source must match destination size", op)
		return false
	}
	if !emit_prefix_rr(a, sz, dr, sr, line) do return false
	emit_bytes(a, 0x0F, 0x40 | cc, modrm_rr(dr.id, sr.id))
	return true
}

// ---------------------------------------------------------------------------
// SSE2 emitters (xmm0..xmm15)
// ---------------------------------------------------------------------------

@(private)
emit_sse_mov :: proc(a: ^Assembler, args: []string, mand: u8, want_mem: Mem_Size, op: string, line: int) -> bool {
	if !need_args(a, args, 2, op, line) do return false
	if is_mem_operand(args[0]) {
		m, mok := parse_mem_operand(args[0], a, line)
		if !mok do return false
		if !check_mem_size(a, m, want_mem, op, line) do return false
		sr, sok := parse_reg(strings.to_lower(args[1], context.temp_allocator))
		if !sok || sr.kind != .Xmm { set_err(a, line, "%s store source must be an XMM register", op); return false }
		emit_sse_prefix_rm(a, mand, false, sr.id, m)
		emit_bytes(a, 0x0F, 0x11)
		return emit_mem_modrm(a, sr.id, m, 0, line)
	}
	dr, dok := parse_reg(strings.to_lower(args[0], context.temp_allocator))
	if !dok || dr.kind != .Xmm { set_err(a, line, "%s destination must be an XMM register", op); return false }
	if is_mem_operand(args[1]) {
		m, mok := parse_mem_operand(args[1], a, line)
		if !mok do return false
		if !check_mem_size(a, m, want_mem, op, line) do return false
		emit_sse_prefix_rm(a, mand, false, dr.id, m)
		emit_bytes(a, 0x0F, 0x10)
		return emit_mem_modrm(a, dr.id, m, 0, line)
	}
	sr, sok := parse_reg(strings.to_lower(args[1], context.temp_allocator))
	if !sok || sr.kind != .Xmm { set_err(a, line, "%s source must be an XMM register or memory", op); return false }
	emit_sse_prefix_rr(a, mand, false, dr.id, sr.id)
	emit_bytes(a, 0x0F, 0x10, modrm_rr(dr.id, sr.id))
	return true
}

@(private)
emit_sse_mov_packed :: proc(a: ^Assembler, args: []string, mand, load_op, store_op: u8, op: string, line: int) -> bool {
	if !need_args(a, args, 2, op, line) do return false
	if is_mem_operand(args[0]) {
		m, mok := parse_mem_operand(args[0], a, line)
		if !mok do return false
		if !check_mem_size(a, m, .Xmm, op, line) do return false
		sr, sok := parse_reg(strings.to_lower(args[1], context.temp_allocator))
		if !sok || sr.kind != .Xmm { set_err(a, line, "%s store source must be XMM", op); return false }
		emit_sse_prefix_rm(a, mand, false, sr.id, m)
		emit_bytes(a, 0x0F, store_op)
		return emit_mem_modrm(a, sr.id, m, 0, line)
	}
	dr, dok := parse_reg(strings.to_lower(args[0], context.temp_allocator))
	if !dok || dr.kind != .Xmm { set_err(a, line, "%s destination must be XMM", op); return false }
	if is_mem_operand(args[1]) {
		m, mok := parse_mem_operand(args[1], a, line)
		if !mok do return false
		if !check_mem_size(a, m, .Xmm, op, line) do return false
		emit_sse_prefix_rm(a, mand, false, dr.id, m)
		emit_bytes(a, 0x0F, load_op)
		return emit_mem_modrm(a, dr.id, m, 0, line)
	}
	sr, sok := parse_reg(strings.to_lower(args[1], context.temp_allocator))
	if !sok || sr.kind != .Xmm { set_err(a, line, "%s source must be XMM or memory", op); return false }
	emit_sse_prefix_rr(a, mand, false, dr.id, sr.id)
	emit_bytes(a, 0x0F, load_op, modrm_rr(dr.id, sr.id))
	return true
}

@(private)
emit_movqd :: proc(a: ^Assembler, args: []string, is_q: bool, line: int) -> bool {
	op := "movq" if is_q else "movd"
	want_mem: Mem_Size = .Qword if is_q else .Dword
	if !need_args(a, args, 2, op, line) do return false
	want_gpr: Reg_Kind = .Gpr64 if is_q else .Gpr32
	dr, dok := parse_reg(strings.to_lower(args[0], context.temp_allocator))
	sr, sok := parse_reg(strings.to_lower(args[1], context.temp_allocator))

	if is_q && dok && sok && dr.kind == .Xmm && sr.kind == .Xmm {
		emit_sse_prefix_rr(a, 0xF3, false, dr.id, sr.id)
		emit_bytes(a, 0x0F, 0x7E, modrm_rr(dr.id, sr.id))
		return true
	}
	if dok && dr.kind == .Xmm && sok && sr.kind == want_gpr {
		emit_sse_prefix_rr(a, 0x66, is_q, dr.id, sr.id)
		emit_bytes(a, 0x0F, 0x6E, modrm_rr(dr.id, sr.id))
		return true
	}
	if dok && dr.kind == want_gpr && sok && sr.kind == .Xmm {
		emit_sse_prefix_rr(a, 0x66, is_q, sr.id, dr.id)
		emit_bytes(a, 0x0F, 0x7E, modrm_rr(sr.id, dr.id))
		return true
	}
	if dok && dr.kind == .Xmm && is_mem_operand(args[1]) {
		m, mok := parse_mem_operand(args[1], a, line)
		if !mok do return false
		if !check_mem_size(a, m, want_mem, op, line) do return false
		if is_q {
			emit_sse_prefix_rm(a, 0xF3, false, dr.id, m)
			emit_bytes(a, 0x0F, 0x7E)
		} else {
			emit_sse_prefix_rm(a, 0x66, false, dr.id, m)
			emit_bytes(a, 0x0F, 0x6E)
		}
		return emit_mem_modrm(a, dr.id, m, 0, line)
	}
	if is_mem_operand(args[0]) && sok && sr.kind == .Xmm {
		m, mok := parse_mem_operand(args[0], a, line)
		if !mok do return false
		if !check_mem_size(a, m, want_mem, op, line) do return false
		emit_sse_prefix_rm(a, 0x66, false, sr.id, m)
		emit_bytes(a, 0x0F, 0xD6 if is_q else 0x7E)
		return emit_mem_modrm(a, sr.id, m, 0, line)
	}
	set_err(a, line, "invalid operands for %s: '%s', '%s'", op, args[0], args[1])
	return false
}

@(private)
emit_sse_binop :: proc(a: ^Assembler, args: []string, mand, op2: u8, want_mem: Mem_Size, op: string, line: int) -> bool {
	if !need_args(a, args, 2, op, line) do return false
	dr, dok := parse_reg(strings.to_lower(args[0], context.temp_allocator))
	if !dok || dr.kind != .Xmm {
		set_err(a, line, "%s destination must be an XMM register: '%s'", op, args[0])
		return false
	}
	if is_mem_operand(args[1]) {
		m, mok := parse_mem_operand(args[1], a, line)
		if !mok do return false
		if !check_mem_size(a, m, want_mem, op, line) do return false
		emit_sse_prefix_rm(a, mand, false, dr.id, m)
		emit_bytes(a, 0x0F, op2)
		return emit_mem_modrm(a, dr.id, m, 0, line)
	}
	sr, sok := parse_reg(strings.to_lower(args[1], context.temp_allocator))
	if !sok || sr.kind != .Xmm {
		set_err(a, line, "%s source must be XMM or memory: '%s'", op, args[1])
		return false
	}
	emit_sse_prefix_rr(a, mand, false, dr.id, sr.id)
	emit_bytes(a, 0x0F, op2, modrm_rr(dr.id, sr.id))
	return true
}

@(private)
emit_cvtsi2fp :: proc(a: ^Assembler, args: []string, mand: u8, op: string, line: int) -> bool {
	if !need_args(a, args, 2, op, line) do return false
	dr, dok := parse_reg(strings.to_lower(args[0], context.temp_allocator))
	if !dok || dr.kind != .Xmm {
		set_err(a, line, "%s destination must be XMM", op)
		return false
	}
	if is_mem_operand(args[1]) {
		m, mok := parse_mem_operand(args[1], a, line)
		if !mok do return false
		if m.size != .Auto && m.size != .Dword && m.size != .Qword {
			set_err(a, line, "%s memory source must be dword or qword", op)
			return false
		}
		w := m.size != .Dword
		emit_sse_prefix_rm(a, mand, w, dr.id, m)
		emit_bytes(a, 0x0F, 0x2A)
		return emit_mem_modrm(a, dr.id, m, 0, line)
	}
	sr, sok := parse_reg(strings.to_lower(args[1], context.temp_allocator))
	if !sok || (sr.kind != .Gpr32 && sr.kind != .Gpr64) {
		set_err(a, line, "%s source must be 32/64-bit GPR or memory", op)
		return false
	}
	emit_sse_prefix_rr(a, mand, sr.kind == .Gpr64, dr.id, sr.id)
	emit_bytes(a, 0x0F, 0x2A, modrm_rr(dr.id, sr.id))
	return true
}

@(private)
emit_cvtfp2si :: proc(a: ^Assembler, args: []string, mand, op2: u8, want_mem: Mem_Size, op: string, line: int) -> bool {
	if !need_args(a, args, 2, op, line) do return false
	dr, dok := parse_reg(strings.to_lower(args[0], context.temp_allocator))
	if !dok || (dr.kind != .Gpr32 && dr.kind != .Gpr64) {
		set_err(a, line, "%s destination must be 32/64-bit GPR", op)
		return false
	}
	w := dr.kind == .Gpr64
	if is_mem_operand(args[1]) {
		m, mok := parse_mem_operand(args[1], a, line)
		if !mok do return false
		if !check_mem_size(a, m, want_mem, op, line) do return false
		emit_sse_prefix_rm(a, mand, w, dr.id, m)
		emit_bytes(a, 0x0F, op2)
		return emit_mem_modrm(a, dr.id, m, 0, line)
	}
	sr, sok := parse_reg(strings.to_lower(args[1], context.temp_allocator))
	if !sok || sr.kind != .Xmm {
		set_err(a, line, "%s source must be XMM or memory", op)
		return false
	}
	emit_sse_prefix_rr(a, mand, w, dr.id, sr.id)
	emit_bytes(a, 0x0F, op2, modrm_rr(dr.id, sr.id))
	return true
}
