// Standalone Linux ELF64 and Windows PE64 executable emitters (ported from asm.py
// and extended with 16-byte aligned entry stubs, optional writable .data sections,
// and POSIX 0755 permissions for ELF outputs).
package loki_asm

import "core:encoding/endian"
import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"

@(private)
align_up :: proc(val, alignment: u64) -> u64 {
	return (val + alignment - 1) & ~(alignment - 1)
}

@(private)
put16 :: proc(buf: ^[dynamic]u8, v: u16) {
	b: [2]u8
	endian.put_u16(b[:], .Little, v)
	append(buf, ..b[:])
}

@(private)
put32 :: proc(buf: ^[dynamic]u8, v: u32) {
	b: [4]u8
	endian.put_u32(b[:], .Little, v)
	append(buf, ..b[:])
}

@(private)
put32i :: proc(buf: ^[dynamic]u8, v: i32) {
	b: [4]u8
	endian.put_i32(b[:], .Little, v)
	append(buf, ..b[:])
}

@(private)
put64 :: proc(buf: ^[dynamic]u8, v: u64) {
	b: [8]u8
	endian.put_u64(b[:], .Little, v)
	append(buf, ..b[:])
}

// ---------------------------------------------------------------------------
// Linux ELF64
// ---------------------------------------------------------------------------

// Wraps single-section assembled x86-64 code in a minimal Linux ELF64 executable.
// Header (120B) + padded stub (24B) = 144B (0x90), so user code starts 16-byte aligned.
build_elf64 :: proc(code: []u8, allocator := context.allocator) -> []u8 {
	stub := [24]u8{
		0xE8, 0x13, 0x00, 0x00, 0x00,             // call +19 -> offset 24
		0x48, 0x89, 0xC7,                         // mov rdi, rax
		0x48, 0xC7, 0xC0, 0x3C, 0x00, 0x00, 0x00, // mov rax, 60 (sys_exit)
		0x0F, 0x05,                               // syscall
		0x90, 0x90, 0x90, 0x90, 0x90, 0x90, 0x90, // pad to 24B (hdr+stub = 144B, 16B aligned)
	}
	base_vaddr :: u64(0x400000)
	hdr_size :: u64(64 + 56)
	total_size := hdr_size + u64(len(stub) + len(code))

	out := make([dynamic]u8, 0, int(total_size), allocator)

	// ELF64 Header (64 bytes)
	ident := [16]u8{0x7F, 'E', 'L', 'F', 2, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0}
	append(&out, ..ident[:])
	put16(&out, 2)                      // e_type = ET_EXEC
	put16(&out, 62)                     // e_machine = EM_X86_64
	put32(&out, 1)                      // e_version
	put64(&out, base_vaddr + hdr_size)  // e_entry
	put64(&out, 64)                     // e_phoff
	put64(&out, 0)                      // e_shoff
	put32(&out, 0)                      // e_flags
	put16(&out, 64)                     // e_ehsize
	put16(&out, 56)                     // e_phentsize
	put16(&out, 1)                      // e_phnum
	put16(&out, 0)                      // e_shentsize
	put16(&out, 0)                      // e_shnum
	put16(&out, 0)                      // e_shstrndx

	// Program Header (56 bytes): PT_LOAD RX
	put32(&out, 1)                      // p_type = PT_LOAD
	put32(&out, 5)                      // p_flags = PF_R | PF_X
	put64(&out, 0)                      // p_offset
	put64(&out, base_vaddr)             // p_vaddr
	put64(&out, base_vaddr)             // p_paddr
	put64(&out, total_size)             // p_filesz
	put64(&out, total_size)             // p_memsz
	put64(&out, 0x1000)                 // p_align

	append(&out, ..stub[:])
	append(&out, ..code)
	return out[:]
}

// Emits a Linux ELF64 executable from a two-section Program (.text RX + optional .data RW).
build_elf64_prog :: proc(p: ^Program, allocator := context.allocator) -> (elf: []u8, err: string) {
	if !p.has_data || len(p.data) == 0 {
		resolved, rerr := program_resolve_text(p, 0, 0, context.temp_allocator)
		if rerr != "" do return nil, rerr
		return build_elf64(resolved, allocator), ""
	}

	// 2 program headers: 64 + 112 = 176B (0xB0, already 16B aligned).
	// Stub padded to 32B -> user code starts at base_vaddr + 208 (0x4000D0, 16B aligned).
	stub := [32]u8{
		0xE8, 0x1B, 0x00, 0x00, 0x00,             // call +27 -> offset 32
		0x48, 0x89, 0xC7,                         // mov rdi, rax
		0x48, 0xC7, 0xC0, 0x3C, 0x00, 0x00, 0x00, // mov rax, 60 (sys_exit)
		0x0F, 0x05,                               // syscall
		0x90, 0x90, 0x90, 0x90, 0x90, 0x90, 0x90, 0x90,
		0x90, 0x90, 0x90, 0x90, 0x90, 0x90, 0x90,
	}
	base_vaddr :: u64(0x400000)
	hdr_size :: u64(64 + 56 * 2)
	text_file_off := hdr_size + u64(len(stub))
	text_vaddr := base_vaddr + text_file_off
	text_seg_end := text_file_off + u64(len(p.text))
	data_file_off := align_up(text_seg_end, 0x1000)
	data_vaddr := base_vaddr + data_file_off
	total_size := data_file_off + u64(len(p.data))

	resolved, rerr := program_resolve_text(p, text_vaddr, data_vaddr, context.temp_allocator)
	if rerr != "" do return nil, rerr

	out := make([dynamic]u8, 0, int(total_size), allocator)

	ident := [16]u8{0x7F, 'E', 'L', 'F', 2, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0}
	append(&out, ..ident[:])
	put16(&out, 2)
	put16(&out, 62)
	put32(&out, 1)
	put64(&out, base_vaddr + hdr_size)
	put64(&out, 64)
	put64(&out, 0)
	put32(&out, 0)
	put16(&out, 64)
	put16(&out, 56)
	put16(&out, 2) // 2 program headers
	put16(&out, 0)
	put16(&out, 0)
	put16(&out, 0)

	// Phdr 0: .text (RX)
	put32(&out, 1); put32(&out, 5)
	put64(&out, 0); put64(&out, base_vaddr); put64(&out, base_vaddr)
	put64(&out, text_seg_end); put64(&out, text_seg_end); put64(&out, 0x1000)

	// Phdr 1: .data (RW)
	put32(&out, 1); put32(&out, 6)
	put64(&out, data_file_off); put64(&out, data_vaddr); put64(&out, data_vaddr)
	put64(&out, u64(len(p.data))); put64(&out, u64(len(p.data))); put64(&out, 0x1000)

	append(&out, ..stub[:])
	append(&out, ..resolved)
	for u64(len(out)) < data_file_off do append(&out, 0)
	append(&out, ..p.data[:])
	return out[:], ""
}

// ---------------------------------------------------------------------------
// Windows PE64
// ---------------------------------------------------------------------------

// Wraps single-section assembled x86-64 code in a minimal Windows PE64 executable.
// Entry stub is padded to 32 bytes (0x20), so user code starts at RVA 0x1020 (16-byte aligned).
build_pe64 :: proc(code: []u8, allocator := context.allocator) -> []u8 {
	return build_pe64_sections(code, nil, allocator)
}

// A kernel32.dll function whose address the Windows loader writes into .data.
@(private)
Pe_Import :: struct {
	name: string,
	slot: int, // offset in .data
}

PE_IMPORT_PREFIX :: "_imp_"

// Emits a Windows PE64 executable from a two-section Program (.text RX + optional .data RW).
// A .data label `_imp_Name: dq 0` imports kernel32's `Name`: call it with
// `call qword [rip + _imp_Name]`.
build_pe64_prog :: proc(p: ^Program, allocator := context.allocator) -> (pe: []u8, err: string) {
	if !p.has_data || len(p.data) == 0 {
		resolved, rerr := program_resolve_text(p, 0, 0, context.temp_allocator)
		if rerr != "" do return nil, rerr
		return build_pe64_sections(resolved, nil, allocator), ""
	}
	image_base :: u64(0x140000000)
	sect_align :: u64(0x1000)
	text_rva :: u64(0x1000)
	stub_len :: u64(32)
	text_vsize := stub_len + u64(len(p.text))
	data_rva := text_rva + align_up(text_vsize, sect_align)

	resolved, rerr := program_resolve_text(p, image_base + text_rva + stub_len, image_base + data_rva, context.temp_allocator)
	if rerr != "" do return nil, rerr

	imports := make([dynamic]Pe_Import, context.temp_allocator)
	for name, def in p.labels {
		if def.section == .Data && strings.has_prefix(name, PE_IMPORT_PREFIX) {
			if def.offset + 8 > len(p.data) do return nil, fmt.aprintf("'%s' needs a dq", name)
			append(&imports, Pe_Import{name[len(PE_IMPORT_PREFIX):], def.offset})
		}
	}
	slice.sort_by(imports[:], proc(a, b: Pe_Import) -> bool { return a.slot < b.slot })
	data := slice.clone(p.data[:], context.temp_allocator) // the import slots get filled in
	return build_pe64_sections(resolved, data, allocator, imports[:]), ""
}

@(private)
build_pe64_sections :: proc(code: []u8, data: []u8, allocator := context.allocator, imports: []Pe_Import = nil) -> []u8 {
	file_align :: u64(0x200)
	sect_align :: u64(0x1000)
	image_base :: u64(0x140000000)

	has_data := len(data) > 0
	num_sections: u16 = 3 if has_data else 2

	text_rva :: u64(0x1000)
	stub_len :: u64(32) // padded to 16B multiple -> user code starts at RVA 0x1020
	text_vsize := stub_len + u64(len(code))
	text_raw_size := align_up(text_vsize, file_align)

	data_rva := text_rva + align_up(text_vsize, sect_align)
	data_vsize := u64(len(data))
	data_raw_size := align_up(data_vsize, file_align) if has_data else 0

	idata_rva := (data_rva + align_up(data_vsize, sect_align)) if has_data else data_rva

	// One descriptor for ExitProcess, one for each import, and an empty one to end the list.
	desc_size := u64(20 * (len(imports) + 2))
	ilt_rva := idata_rva + desc_size
	iat_rva := ilt_rva + 0x10
	dll_name_rva := ilt_rva + 0x20
	hint_name_rva := ilt_rva + 0x30
	extra_rva := hint_name_rva + 16 // for each import: its lookup table (16 bytes), then its name

	// The indirect call to ExitProcess sits at bytes [12..18), so RIP after it is text_rva + 18.
	iat_disp := i32(i64(iat_rva) - i64(text_rva + 18))

	idata := make([dynamic]u8, 0, 128, context.temp_allocator)
	put32(&idata, u32(ilt_rva))
	put32(&idata, 0)
	put32(&idata, 0)
	put32(&idata, u32(dll_name_rva))
	put32(&idata, u32(iat_rva))
	next_rva := extra_rva
	for im in imports {
		put32(&idata, u32(next_rva))
		put32(&idata, 0)
		put32(&idata, 0)
		put32(&idata, u32(dll_name_rva))
		put32(&idata, u32(data_rva + u64(im.slot)))
		next_rva += 16 + align_up(u64(2 + len(im.name) + 1), 8)
	}
	for _ in 0 ..< 20 do append(&idata, 0)
	put64(&idata, hint_name_rva)
	put64(&idata, 0)
	put64(&idata, hint_name_rva)
	put64(&idata, 0)
	append(&idata, ..transmute([]u8)string("kernel32.dll\x00\x00\x00\x00"))
	put16(&idata, 0)
	append(&idata, ..transmute([]u8)string("ExitProcess\x00\x00\x00"))
	next_rva = extra_rva
	for im in imports {
		put64(&idata, next_rva + 16)
		put64(&idata, 0)
		// The slot must hold it too: the loader skips an import whose slot is 0.
		endian.put_u64(data[im.slot:][:8], .Little, next_rva + 16)
		put16(&idata, 0)
		append(&idata, im.name)
		append(&idata, 0)
		for len(idata) % 8 != int(desc_size % 8) do append(&idata, 0)
		next_rva += 16 + align_up(u64(2 + len(im.name) + 1), 8)
	}

	idata_vsize := u64(len(idata))
	idata_raw_size := align_up(idata_vsize, file_align)
	size_of_image := idata_rva + align_up(idata_vsize, sect_align)

	out := make([dynamic]u8, 0, int(file_align + text_raw_size + data_raw_size + idata_raw_size), allocator)

	// DOS header (64 bytes, e_lfanew = 0x40)
	append(&out, 'M', 'Z')
	for _ in 0 ..< 58 do append(&out, 0)
	put32(&out, 0x40)

	// PE signature + COFF header
	append(&out, 'P', 'E', 0, 0)
	put16(&out, 0x8664)
	put16(&out, num_sections)
	put32(&out, 0)
	put32(&out, 0)
	put32(&out, 0)
	put16(&out, 240)
	put16(&out, 0x0022)

	// Optional header (PE32+ standard + Windows fields)
	put16(&out, 0x020B)
	append(&out, 14, 0)
	put32(&out, u32(text_raw_size))
	put32(&out, u32(data_raw_size + idata_raw_size))
	put32(&out, 0)
	put32(&out, u32(text_rva))
	put32(&out, u32(text_rva))

	put64(&out, image_base)
	put32(&out, u32(sect_align))
	put32(&out, u32(file_align))
	put16(&out, 6); put16(&out, 0)
	put16(&out, 0); put16(&out, 0)
	put16(&out, 6); put16(&out, 0)
	put32(&out, 0)
	put32(&out, u32(size_of_image))
	put32(&out, u32(file_align))
	put32(&out, 0)
	put16(&out, 3)
	put16(&out, 0)
	put64(&out, 0x100000)
	put64(&out, 0x1000)
	put64(&out, 0x100000)
	put64(&out, 0x1000)
	put32(&out, 0)
	put32(&out, 16)

	// 16 Data Directories (128 bytes)
	dd_start := len(out)
	for _ in 0 ..< 16 * 8 do append(&out, 0)
	endian.put_u32(out[dd_start + 1 * 8 : dd_start + 1 * 8 + 4], .Little, u32(idata_rva))
	endian.put_u32(out[dd_start + 1 * 8 + 4 : dd_start + 1 * 8 + 8], .Little, u32(desc_size))
	endian.put_u32(out[dd_start + 12 * 8 : dd_start + 12 * 8 + 4], .Little, u32(iat_rva))
	endian.put_u32(out[dd_start + 12 * 8 + 4 : dd_start + 12 * 8 + 8], .Little, 16)

	// .text section header (40 bytes, RX)
	append(&out, ..transmute([]u8)string(".text\x00\x00\x00"))
	put32(&out, u32(text_vsize))
	put32(&out, u32(text_rva))
	put32(&out, u32(text_raw_size))
	put32(&out, u32(file_align))
	put32(&out, 0); put32(&out, 0)
	put16(&out, 0); put16(&out, 0)
	put32(&out, 0x60000020)

	// Optional .data section header (40 bytes, RW)
	if has_data {
		append(&out, ..transmute([]u8)string(".data\x00\x00\x00"))
		put32(&out, u32(data_vsize))
		put32(&out, u32(data_rva))
		put32(&out, u32(data_raw_size))
		put32(&out, u32(file_align + text_raw_size))
		put32(&out, 0); put32(&out, 0)
		put16(&out, 0); put16(&out, 0)
		put32(&out, 0xC0000040)
	}

	// .idata section header (40 bytes)
	append(&out, ..transmute([]u8)string(".idata\x00\x00"))
	put32(&out, u32(idata_vsize))
	put32(&out, u32(idata_rva))
	put32(&out, u32(idata_raw_size))
	put32(&out, u32(file_align + text_raw_size + data_raw_size))
	put32(&out, 0); put32(&out, 0)
	put16(&out, 0); put16(&out, 0)
	put32(&out, 0xC0000040)

	// Pad headers to file_align
	for u64(len(out)) < file_align do append(&out, 0)

	// .text section: 32-byte aligned entry stub + user code + padding
	text_start := len(out)
	append(&out,
		0x48, 0x83, 0xEC, 0x28,             // sub rsp, 40             (0..3)
		0xE8, 0x17, 0x00, 0x00, 0x00,       // call +23 -> offset 32   (4..8)
		0x48, 0x89, 0xC1,                   // mov rcx, rax            (9..11)
		0xFF, 0x15,                         // call [rip + iat_disp]   (12..17)
	)
	put32i(&out, iat_disp)
	for _ in 0 ..< 14 do append(&out, 0x90) // NOP pad to 32 bytes     (18..31)
	append(&out, ..code)
	for u64(len(out) - text_start) < text_raw_size do append(&out, 0)

	// Optional .data section + padding
	if has_data {
		data_start := len(out)
		append(&out, ..data)
		for u64(len(out) - data_start) < data_raw_size do append(&out, 0)
	}

	// .idata section + padding
	idata_start := len(out)
	append(&out, ..idata[:])
	for u64(len(out) - idata_start) < idata_raw_size do append(&out, 0)

	return out[:]
}

write_file_bytes :: proc(path: string, data: []u8) -> bool {
	// Not libc.fopen: that doesn't take UTF-8 paths on Windows.
	return os.write_entire_file(path, data) == nil
}

write_elf64 :: proc(code: []u8, path: string) -> bool {
	data := build_elf64(code, context.temp_allocator)
	if !write_file_bytes(path, data) do return false
	platform_make_executable(path)
	return true
}

write_elf64_prog :: proc(p: ^Program, path: string) -> (ok: bool, err: string) {
	data, berr := build_elf64_prog(p, context.temp_allocator)
	if berr != "" do return false, berr
	if !write_file_bytes(path, data) do return false, "failed to write ELF64 file"
	platform_make_executable(path)
	return true, ""
}

write_pe64 :: proc(code: []u8, path: string) -> bool {
	data := build_pe64(code, context.temp_allocator)
	return write_file_bytes(path, data)
}

write_pe64_prog :: proc(p: ^Program, path: string) -> (ok: bool, err: string) {
	data, berr := build_pe64_prog(p, context.temp_allocator)
	if berr != "" do return false, berr
	if !write_file_bytes(path, data) do return false, "failed to write PE64 file"
	return true, ""
}
