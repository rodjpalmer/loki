// Standalone Linux ELF64 and Windows PE64 executable emitters (ported from asm.py).
package loki_asm

import "core:c/libc"
import "core:encoding/endian"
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

// Wraps assembled x86-64 code in a minimal Linux ELF64 executable whose entry
// stub calls the code and exits with rax via sys_exit(60).
build_elf64 :: proc(code: []u8, allocator := context.allocator) -> []u8 {
	stub := [17]u8{
		0xE8, 0x0C, 0x00, 0x00, 0x00,             // call +12
		0x48, 0x89, 0xC7,                         // mov rdi, rax
		0x48, 0xC7, 0xC0, 0x3C, 0x00, 0x00, 0x00, // mov rax, 60 (sys_exit)
		0x0F, 0x05,                               // syscall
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

	// Program Header (56 bytes)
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

// Wraps assembled x86-64 code in a minimal Windows PE64 executable whose entry
// stub calls the code and passes rax to kernel32!ExitProcess.
build_pe64 :: proc(code: []u8, allocator := context.allocator) -> []u8 {
	file_align :: u64(0x200)
	sect_align :: u64(0x1000)
	image_base :: u64(0x140000000)

	text_rva :: u64(0x1000)
	stub_len :: u64(18)
	text_vsize := stub_len + u64(len(code))
	text_raw_size := align_up(text_vsize, file_align)
	idata_rva := text_rva + align_up(text_vsize, sect_align)

	ilt_rva := idata_rva + 0x28
	iat_rva := idata_rva + 0x38
	dll_name_rva := idata_rva + 0x48
	hint_name_rva := idata_rva + 0x58

	iat_disp := i32(i64(iat_rva) - i64(text_rva + stub_len))

	// Build .idata content
	idata := make([dynamic]u8, 0, 128, context.temp_allocator)
	put32(&idata, u32(ilt_rva))
	put32(&idata, 0)
	put32(&idata, 0)
	put32(&idata, u32(dll_name_rva))
	put32(&idata, u32(iat_rva))
	for _ in 0 ..< 20 do append(&idata, 0)
	put64(&idata, hint_name_rva)
	put64(&idata, 0)
	put64(&idata, hint_name_rva)
	put64(&idata, 0)
	append(&idata, ..transmute([]u8)string("kernel32.dll\x00\x00\x00\x00"))
	put16(&idata, 0)
	append(&idata, ..transmute([]u8)string("ExitProcess\x00\x00\x00"))

	idata_vsize := u64(len(idata))
	idata_raw_size := align_up(idata_vsize, file_align)
	size_of_image := idata_rva + align_up(idata_vsize, sect_align)

	out := make([dynamic]u8, 0, int(file_align + text_raw_size + idata_raw_size), allocator)

	// DOS header (64 bytes, e_lfanew = 0x40)
	append(&out, 'M', 'Z')
	for _ in 0 ..< 58 do append(&out, 0)
	put32(&out, 0x40)

	// PE signature + COFF header
	append(&out, 'P', 'E', 0, 0)
	put16(&out, 0x8664)                 // AMD64
	put16(&out, 2)                      // 2 sections
	put32(&out, 0)                      // TimeDateStamp
	put32(&out, 0)                      // PointerToSymbolTable
	put32(&out, 0)                      // NumberOfSymbols
	put16(&out, 240)                    // SizeOfOptionalHeader
	put16(&out, 0x0022)                 // EXECUTABLE_IMAGE | LARGE_ADDRESS_AWARE

	// Optional header (PE32+ standard + Windows fields)
	put16(&out, 0x020B)                 // Magic PE32+
	append(&out, 14, 0)                 // Linker version
	put32(&out, u32(text_raw_size))     // SizeOfCode
	put32(&out, u32(idata_raw_size))    // SizeOfInitializedData
	put32(&out, 0)                      // SizeOfUninitializedData
	put32(&out, u32(text_rva))          // AddressOfEntryPoint
	put32(&out, u32(text_rva))          // BaseOfCode

	put64(&out, image_base)             // ImageBase
	put32(&out, u32(sect_align))        // SectionAlignment
	put32(&out, u32(file_align))        // FileAlignment
	put16(&out, 6); put16(&out, 0)      // OS version
	put16(&out, 0); put16(&out, 0)      // Image version
	put16(&out, 6); put16(&out, 0)      // Subsystem version
	put32(&out, 0)                      // Win32VersionValue
	put32(&out, u32(size_of_image))     // SizeOfImage
	put32(&out, u32(file_align))        // SizeOfHeaders
	put32(&out, 0)                      // CheckSum
	put16(&out, 3)                      // Subsystem = CONSOLE
	put16(&out, 0)                      // DllCharacteristics
	put64(&out, 0x100000)               // SizeOfStackReserve
	put64(&out, 0x1000)                 // SizeOfStackCommit
	put64(&out, 0x100000)               // SizeOfHeapReserve
	put64(&out, 0x1000)                 // SizeOfHeapCommit
	put32(&out, 0)                      // LoaderFlags
	put32(&out, 16)                     // NumberOfRvaAndSizes

	// 16 Data Directories (128 bytes)
	dd_start := len(out)
	for _ in 0 ..< 16 * 8 do append(&out, 0)
	endian.put_u32(out[dd_start + 1 * 8 : dd_start + 1 * 8 + 4], .Little, u32(idata_rva))
	endian.put_u32(out[dd_start + 1 * 8 + 4 : dd_start + 1 * 8 + 8], .Little, 40)
	endian.put_u32(out[dd_start + 12 * 8 : dd_start + 12 * 8 + 4], .Little, u32(iat_rva))
	endian.put_u32(out[dd_start + 12 * 8 + 4 : dd_start + 12 * 8 + 8], .Little, 16)

	// .text section header (40 bytes)
	append(&out, ..transmute([]u8)string(".text\x00\x00\x00"))
	put32(&out, u32(text_vsize))
	put32(&out, u32(text_rva))
	put32(&out, u32(text_raw_size))
	put32(&out, u32(file_align))
	put32(&out, 0); put32(&out, 0)
	put16(&out, 0); put16(&out, 0)
	put32(&out, 0x60000020)

	// .idata section header (40 bytes)
	append(&out, ..transmute([]u8)string(".idata\x00\x00"))
	put32(&out, u32(idata_vsize))
	put32(&out, u32(idata_rva))
	put32(&out, u32(idata_raw_size))
	put32(&out, u32(file_align + text_raw_size))
	put32(&out, 0); put32(&out, 0)
	put16(&out, 0); put16(&out, 0)
	put32(&out, 0xC0000040)

	// Pad headers to file_align
	for u64(len(out)) < file_align do append(&out, 0)

	// .text section: entry stub + assembled code + padding
	text_start := len(out)
	append(&out,
		0x48, 0x83, 0xEC, 0x28,             // sub rsp, 40
		0xE8, 0x09, 0x00, 0x00, 0x00,       // call +9
		0x48, 0x89, 0xC1,                   // mov rcx, rax
		0xFF, 0x15,                         // call [rip + iat_disp]
	)
	put32i(&out, iat_disp)
	append(&out, ..code)
	for u64(len(out) - text_start) < text_raw_size do append(&out, 0)

	// .idata section + padding
	idata_start := len(out)
	append(&out, ..idata[:])
	for u64(len(out) - idata_start) < idata_raw_size do append(&out, 0)

	return out[:]
}

write_file_bytes :: proc(path: string, data: []u8) -> bool {
	cpath := strings.clone_to_cstring(path, context.temp_allocator)
	f := libc.fopen(cpath, "wb")
	if f == nil do return false
	defer libc.fclose(f)
	if len(data) == 0 do return true
	n := libc.fwrite(raw_data(data), 1, uint(len(data)), f)
	return int(n) == len(data)
}

write_elf64 :: proc(code: []u8, path: string) -> bool {
	data := build_elf64(code, context.temp_allocator)
	return write_file_bytes(path, data)
}

write_pe64 :: proc(code: []u8, path: string) -> bool {
	data := build_pe64(code, context.temp_allocator)
	return write_file_bytes(path, data)
}
