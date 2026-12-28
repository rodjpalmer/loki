// loki/asm - Reusable x86-64 assembler, W^X JIT runner, and ELF64/PE64 emitter.
// Ported from py_mini_c/asm.py and extended with 8/16/32/64-bit operands,
// SIB scaled-index addressing, unsigned jumps/setcc/cmovcc, indirect call/jmp,
// SSE2 scalar floating-point (xmm0-xmm15), writable .data sections, and
// Win64/SysV ABI invocation.
package loki_asm

import "core:encoding/endian"
import "core:fmt"
import "core:mem"
import "core:strings"

// ---------------------------------------------------------------------------
// Register, Operand, & Section Model
// ---------------------------------------------------------------------------

Reg_Kind :: enum u8 {
	None,
	Gpr8,
	Gpr16,
	Gpr32,
	Gpr64,
	Xmm,
}

Reg :: struct {
	kind:      Reg_Kind,
	id:        u8,   // 0..15
	high_byte: bool, // ah, ch, dh, bh (ids 4..7 without REX)
	needs_rex: bool, // spl, bpl, sil, dil (ids 4..7 with REX)
}

Mem_Size :: enum u8 {
	Auto,
	Byte  = 1,
	Word  = 2,
	Dword = 4,
	Qword = 8,
	Xmm   = 16,
}

Mem :: struct {
	size:      Mem_Size,
	rip_rel:   bool,
	label:     string, // when rip_rel
	base:      u8,     // 0..15
	has_index: bool,
	index:     u8,     // 0..15 (cannot be 4 / rsp)
	scale:     u8,     // 1, 2, 4, 8
	disp:      i64,
}

Section_Kind :: enum u8 {
	Text,
	Data,
}

Label_Def :: struct {
	section: Section_Kind,
	offset:  int,
}

Fixup :: struct {
	section:      Section_Kind,
	patch_offset: int,
	label:        string,
	extra_bytes:  int, // bytes after the 4-byte rel32 (e.g. trailing immediate on rip-rel)
	line:         int,
}

// Assembled two-section program (.text RX + optional .data RW) with unresolved
// cross-section fixups so JIT, ELF64, and PE64 can place .data at exact page/RVA offsets.
Program :: struct {
	text:       [dynamic]u8,
	data:       [dynamic]u8,
	labels:     map[string]Label_Def,
	fixups:     [dynamic]Fixup,
	has_data:   bool, // true if `section .data` was used
	allocator:  mem.Allocator,
}

Assembler :: struct {
	section:  Section_Kind,
	text:     [dynamic]u8,
	data:     [dynamic]u8,
	has_data: bool,
	labels:   map[string]Label_Def,
	fixups:   [dynamic]Fixup,
	err:      string,
}

assembler_init :: proc(allocator := context.allocator) -> Assembler {
	return Assembler{
		section = .Text,
		text    = make([dynamic]u8, allocator),
		data    = make([dynamic]u8, allocator),
		labels  = make(map[string]Label_Def, 32, allocator),
		fixups  = make([dynamic]Fixup, allocator),
	}
}

assembler_destroy :: proc(a: ^Assembler) {
	for k in a.labels do delete(k, a.text.allocator)
	for fx in a.fixups do delete(fx.label, a.text.allocator)
	delete(a.text)
	delete(a.data)
	delete(a.labels)
	delete(a.fixups)
	if a.err != "" do delete(a.err)
	a^ = {}
}

program_destroy :: proc(p: ^Program) {
	for k in p.labels do delete(k, p.allocator)
	for fx in p.fixups do delete(fx.label, p.allocator)
	delete(p.text)
	delete(p.data)
	delete(p.labels)
	delete(p.fixups)
	p^ = {}
}

cur_buf :: proc(a: ^Assembler) -> ^[dynamic]u8 {
	return &a.data if a.section == .Data else &a.text
}

// ---------------------------------------------------------------------------
// Register lookup
// ---------------------------------------------------------------------------

parse_reg :: proc(name: string) -> (Reg, bool) {
	switch name {
	// 64-bit GPRs
	case "rax": return Reg{.Gpr64, 0, false, false}, true
	case "rcx": return Reg{.Gpr64, 1, false, false}, true
	case "rdx": return Reg{.Gpr64, 2, false, false}, true
	case "rbx": return Reg{.Gpr64, 3, false, false}, true
	case "rsp": return Reg{.Gpr64, 4, false, false}, true
	case "rbp": return Reg{.Gpr64, 5, false, false}, true
	case "rsi": return Reg{.Gpr64, 6, false, false}, true
	case "rdi": return Reg{.Gpr64, 7, false, false}, true
	case "r8":  return Reg{.Gpr64, 8, false, false}, true
	case "r9":  return Reg{.Gpr64, 9, false, false}, true
	case "r10": return Reg{.Gpr64, 10, false, false}, true
	case "r11": return Reg{.Gpr64, 11, false, false}, true
	case "r12": return Reg{.Gpr64, 12, false, false}, true
	case "r13": return Reg{.Gpr64, 13, false, false}, true
	case "r14": return Reg{.Gpr64, 14, false, false}, true
	case "r15": return Reg{.Gpr64, 15, false, false}, true

	// 32-bit GPRs
	case "eax":  return Reg{.Gpr32, 0, false, false}, true
	case "ecx":  return Reg{.Gpr32, 1, false, false}, true
	case "edx":  return Reg{.Gpr32, 2, false, false}, true
	case "ebx":  return Reg{.Gpr32, 3, false, false}, true
	case "esp":  return Reg{.Gpr32, 4, false, false}, true
	case "ebp":  return Reg{.Gpr32, 5, false, false}, true
	case "esi":  return Reg{.Gpr32, 6, false, false}, true
	case "edi":  return Reg{.Gpr32, 7, false, false}, true
	case "r8d":  return Reg{.Gpr32, 8, false, false}, true
	case "r9d":  return Reg{.Gpr32, 9, false, false}, true
	case "r10d": return Reg{.Gpr32, 10, false, false}, true
	case "r11d": return Reg{.Gpr32, 11, false, false}, true
	case "r12d": return Reg{.Gpr32, 12, false, false}, true
	case "r13d": return Reg{.Gpr32, 13, false, false}, true
	case "r14d": return Reg{.Gpr32, 14, false, false}, true
	case "r15d": return Reg{.Gpr32, 15, false, false}, true

	// 16-bit GPRs
	case "ax":   return Reg{.Gpr16, 0, false, false}, true
	case "cx":   return Reg{.Gpr16, 1, false, false}, true
	case "dx":   return Reg{.Gpr16, 2, false, false}, true
	case "bx":   return Reg{.Gpr16, 3, false, false}, true
	case "sp":   return Reg{.Gpr16, 4, false, false}, true
	case "bp":   return Reg{.Gpr16, 5, false, false}, true
	case "si":   return Reg{.Gpr16, 6, false, false}, true
	case "di":   return Reg{.Gpr16, 7, false, false}, true
	case "r8w":  return Reg{.Gpr16, 8, false, false}, true
	case "r9w":  return Reg{.Gpr16, 9, false, false}, true
	case "r10w": return Reg{.Gpr16, 10, false, false}, true
	case "r11w": return Reg{.Gpr16, 11, false, false}, true
	case "r12w": return Reg{.Gpr16, 12, false, false}, true
	case "r13w": return Reg{.Gpr16, 13, false, false}, true
	case "r14w": return Reg{.Gpr16, 14, false, false}, true
	case "r15w": return Reg{.Gpr16, 15, false, false}, true

	// 8-bit GPRs
	case "al":   return Reg{.Gpr8, 0, false, false}, true
	case "cl":   return Reg{.Gpr8, 1, false, false}, true
	case "dl":   return Reg{.Gpr8, 2, false, false}, true
	case "bl":   return Reg{.Gpr8, 3, false, false}, true
	case "ah":   return Reg{.Gpr8, 4, true, false}, true
	case "ch":   return Reg{.Gpr8, 5, true, false}, true
	case "dh":   return Reg{.Gpr8, 6, true, false}, true
	case "bh":   return Reg{.Gpr8, 7, true, false}, true
	case "spl":  return Reg{.Gpr8, 4, false, true}, true
	case "bpl":  return Reg{.Gpr8, 5, false, true}, true
	case "sil":  return Reg{.Gpr8, 6, false, true}, true
	case "dil":  return Reg{.Gpr8, 7, false, true}, true
	case "r8b":  return Reg{.Gpr8, 8, false, false}, true
	case "r9b":  return Reg{.Gpr8, 9, false, false}, true
	case "r10b": return Reg{.Gpr8, 10, false, false}, true
	case "r11b": return Reg{.Gpr8, 11, false, false}, true
	case "r12b": return Reg{.Gpr8, 12, false, false}, true
	case "r13b": return Reg{.Gpr8, 13, false, false}, true
	case "r14b": return Reg{.Gpr8, 14, false, false}, true
	case "r15b": return Reg{.Gpr8, 15, false, false}, true

	// SSE2 XMM registers
	case "xmm0":  return Reg{.Xmm, 0, false, false}, true
	case "xmm1":  return Reg{.Xmm, 1, false, false}, true
	case "xmm2":  return Reg{.Xmm, 2, false, false}, true
	case "xmm3":  return Reg{.Xmm, 3, false, false}, true
	case "xmm4":  return Reg{.Xmm, 4, false, false}, true
	case "xmm5":  return Reg{.Xmm, 5, false, false}, true
	case "xmm6":  return Reg{.Xmm, 6, false, false}, true
	case "xmm7":  return Reg{.Xmm, 7, false, false}, true
	case "xmm8":  return Reg{.Xmm, 8, false, false}, true
	case "xmm9":  return Reg{.Xmm, 9, false, false}, true
	case "xmm10": return Reg{.Xmm, 10, false, false}, true
	case "xmm11": return Reg{.Xmm, 11, false, false}, true
	case "xmm12": return Reg{.Xmm, 12, false, false}, true
	case "xmm13": return Reg{.Xmm, 13, false, false}, true
	case "xmm14": return Reg{.Xmm, 14, false, false}, true
	case "xmm15": return Reg{.Xmm, 15, false, false}, true
	}
	return {}, false
}

reg_is_gpr :: proc(r: Reg) -> bool {
	return r.kind == .Gpr8 || r.kind == .Gpr16 || r.kind == .Gpr32 || r.kind == .Gpr64
}

reg_bytes :: proc(r: Reg) -> int {
	#partial switch r.kind {
	case .Gpr8:  return 1
	case .Gpr16: return 2
	case .Gpr32: return 4
	case .Gpr64: return 8
	case .Xmm:   return 16
	}
	return 0
}

// ---------------------------------------------------------------------------
// Low-level emission helpers
// ---------------------------------------------------------------------------

emit_u8 :: proc(a: ^Assembler, v: u8) {
	append(cur_buf(a), v)
}

emit_bytes :: proc(a: ^Assembler, bs: ..u8) {
	append(cur_buf(a), ..bs)
}

emit_i16 :: proc(a: ^Assembler, v: i16) {
	buf: [2]u8
	endian.put_i16(buf[:], .Little, v)
	append(cur_buf(a), ..buf[:])
}

emit_u16 :: proc(a: ^Assembler, v: u16) {
	buf: [2]u8
	endian.put_u16(buf[:], .Little, v)
	append(cur_buf(a), ..buf[:])
}

emit_i32 :: proc(a: ^Assembler, v: i32) {
	buf: [4]u8
	endian.put_i32(buf[:], .Little, v)
	append(cur_buf(a), ..buf[:])
}

emit_u32 :: proc(a: ^Assembler, v: u32) {
	buf: [4]u8
	endian.put_u32(buf[:], .Little, v)
	append(cur_buf(a), ..buf[:])
}

emit_i64 :: proc(a: ^Assembler, v: i64) {
	buf: [8]u8
	endian.put_i64(buf[:], .Little, v)
	append(cur_buf(a), ..buf[:])
}

emit_u64 :: proc(a: ^Assembler, v: u64) {
	buf: [8]u8
	endian.put_u64(buf[:], .Little, v)
	append(cur_buf(a), ..buf[:])
}

rex_byte :: proc(w: bool, reg, index, rm: u8) -> u8 {
	b: u8 = 0x40
	if w do b |= 0x08
	if (reg & 8) != 0 do b |= 0x04
	if (index & 8) != 0 do b |= 0x02
	if (rm & 8) != 0 do b |= 0x01
	return b
}

emit_rex_if_needed :: proc(a: ^Assembler, w: bool, reg, index, rm: u8, force: bool, forbid_high_byte: bool, line: int) -> bool {
	need := w || (reg & 8) != 0 || (index & 8) != 0 || (rm & 8) != 0 || force
	if need && forbid_high_byte {
		set_err(a, line, "cannot combine high-byte register (ah/ch/dh/bh) with REX prefix")
		return false
	}
	if need {
		emit_u8(a, rex_byte(w, reg, index, rm))
	}
	return true
}

modrm_rr :: proc(reg, rm: u8) -> u8 {
	return 0xC0 | ((reg & 7) << 3) | (rm & 7)
}

set_err :: proc(a: ^Assembler, line: int, format_str: string, args: ..any) {
	if a.err != "" do return
	msg := fmt.tprintf(format_str, ..args)
	if line > 0 {
		a.err = fmt.aprintf("Line %d: %s", line, msg)
	} else {
		a.err = strings.clone(msg)
	}
}

// Emits ModR/M + optional SIB + displacement (or RIP-relative fixup) for memory operand.
emit_mem_modrm :: proc(a: ^Assembler, reg_field: u8, m: Mem, extra_imm_bytes: int, line: int) -> bool {
	if m.rip_rel {
		emit_u8(a, ((reg_field & 7) << 3) | 0x05)
		append(&a.fixups, Fixup{
			section      = a.section,
			patch_offset = len(cur_buf(a)^),
			label        = strings.clone(m.label, a.text.allocator),
			extra_bytes  = extra_imm_bytes,
			line         = line,
		})
		emit_i32(a, 0)
		return true
	}

	if m.disp < -2147483648 || m.disp > 2147483647 {
		set_err(a, line, "displacement out of 32-bit range: %d", m.disp)
		return false
	}

	base_low := m.base & 7
	reg_low := reg_field & 7

	mod: u8
	disp_len := 0
	if m.disp == 0 && base_low != 5 { // rbp/r13 require disp8=0
		mod = 0x00
	} else if m.disp >= -128 && m.disp <= 127 {
		mod = 0x01
		disp_len = 1
	} else {
		mod = 0x02
		disp_len = 4
	}

	if m.has_index {
		if m.index == 4 {
			set_err(a, line, "rsp cannot be used as an index register")
			return false
		}
		ss: u8
		switch m.scale {
		case 1: ss = 0
		case 2: ss = 1
		case 4: ss = 2
		case 8: ss = 3
		case:
			set_err(a, line, "invalid SIB scale %d (must be 1, 2, 4, or 8)", m.scale)
			return false
		}
		emit_u8(a, (mod << 6) | (reg_low << 3) | 0x04) // rm=4 selects SIB
		emit_u8(a, (ss << 6) | ((m.index & 7) << 3) | base_low)
	} else {
		emit_u8(a, (mod << 6) | (reg_low << 3) | base_low)
		if base_low == 4 { // rsp/r12 require SIB byte
			emit_u8(a, 0x24)
		}
	}

	if disp_len == 1 {
		emit_u8(a, u8(i8(m.disp)))
	} else if disp_len == 4 {
		emit_i32(a, i32(m.disp))
	}
	return true
}

// Emits optional 0x66 (16-bit) + REX prefix for register + memory operand.
emit_prefix_rm :: proc(a: ^Assembler, size: int, reg: Reg, m: Mem, line: int) -> bool {
	if size == 2 do emit_u8(a, 0x66)
	w := size == 8
	idx := m.index if m.has_index else 0
	base := u8(0) if m.rip_rel else m.base
	return emit_rex_if_needed(a, w, reg.id, idx, base, reg.needs_rex, reg.high_byte, line)
}

// Emits optional 0x66 (16-bit) + REX prefix for reg-reg operand.
emit_prefix_rr :: proc(a: ^Assembler, size: int, reg_field: Reg, rm_reg: Reg, line: int) -> bool {
	if size == 2 do emit_u8(a, 0x66)
	w := size == 8
	force := reg_field.needs_rex || rm_reg.needs_rex
	forbid := reg_field.high_byte || rm_reg.high_byte
	return emit_rex_if_needed(a, w, reg_field.id, 0, rm_reg.id, force, forbid, line)
}

// Emits SSE2 mandatory prefix + REX prefix for (reg_field, rm_reg).
emit_sse_prefix_rr :: proc(a: ^Assembler, mand: u8, w: bool, reg_id, rm_id: u8) {
	if mand != 0 do emit_u8(a, mand)
	if w || (reg_id & 8) != 0 || (rm_id & 8) != 0 {
		emit_u8(a, rex_byte(w, reg_id, 0, rm_id))
	}
}

// Emits SSE2 mandatory prefix + REX prefix for (reg_field, mem).
emit_sse_prefix_rm :: proc(a: ^Assembler, mand: u8, w: bool, reg_id: u8, m: Mem) {
	if mand != 0 do emit_u8(a, mand)
	idx := m.index if m.has_index else 0
	base := u8(0) if m.rip_rel else m.base
	if w || (reg_id & 8) != 0 || (idx & 8) != 0 || (base & 8) != 0 {
		emit_u8(a, rex_byte(w, reg_id, idx, base))
	}
}

// Resolves all fixups of a Program into a copy of `text` given the final virtual
// addresses of `.text` (user code start) and `.data` (writable data start).
program_resolve_text :: proc(p: ^Program, text_vaddr, data_vaddr: u64, allocator := context.allocator) -> (resolved: []u8, err: string) {
	out := make([]u8, len(p.text), allocator)
	copy(out, p.text[:])
	for fx in p.fixups {
		if fx.section != .Text {
			delete(out, allocator)
			return nil, fmt.aprintf("Line %d: fixups are only supported in .text", fx.line)
		}
		lbl, ok := p.labels[fx.label]
		if !ok {
			delete(out, allocator)
			return nil, fmt.aprintf("Line %d: undefined label: '%s'", fx.line, fx.label)
		}
		target_va := (text_vaddr if lbl.section == .Text else data_vaddr) + u64(lbl.offset)
		next_rip := text_vaddr + u64(fx.patch_offset + 4 + fx.extra_bytes)
		rel := i64(target_va) - i64(next_rip)
		if rel < -2147483648 || rel > 2147483647 {
			delete(out, allocator)
			return nil, fmt.aprintf("Line %d: relative offset to '%s' out of 32-bit range", fx.line, fx.label)
		}
		endian.put_i32(out[fx.patch_offset : fx.patch_offset + 4], .Little, i32(rel))
	}
	return out, ""
}
