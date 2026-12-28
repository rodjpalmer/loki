#+build windows
package loki_asm

import "core:mem"
import win32 "core:sys/windows"

@(private)
platform_jit_alloc :: proc(code: []u8, data: []u8) -> (Jit_Buf, string) {
	text_aligned := int(align_up(u64(len(code)), JIT_PAGE_SIZE))
	data_aligned := int(align_up(u64(len(data)), JIT_PAGE_SIZE)) if len(data) > 0 else 0
	total := text_aligned + data_aligned

	ptr := win32.VirtualAlloc(nil, win32.SIZE_T(total), win32.MEM_COMMIT | win32.MEM_RESERVE, win32.PAGE_READWRITE)
	if ptr == nil do return {}, "VirtualAlloc failed"

	mem.copy(ptr, raw_data(code), len(code))
	if len(data) > 0 {
		dst := rawptr(uintptr(ptr) + uintptr(text_aligned))
		mem.copy(dst, raw_data(data), len(data))
	}

	// Mark only the .text page range as RX; any trailing .data pages remain RW.
	old_prot: win32.DWORD
	if !win32.VirtualProtect(ptr, win32.SIZE_T(text_aligned), win32.PAGE_EXECUTE_READ, &old_prot) {
		_ = win32.VirtualFree(ptr, 0, win32.MEM_RELEASE)
		return {}, "VirtualProtect(PAGE_EXECUTE_READ) failed"
	}
	return Jit_Buf{ptr = ptr, size = len(code), alloc_size = total}, ""
}

@(private)
platform_jit_free :: proc(buf: Jit_Buf) {
	if buf.ptr != nil {
		_ = win32.VirtualFree(buf.ptr, 0, win32.MEM_RELEASE)
	}
}

@(private)
platform_make_executable :: proc(path: string) {
	// No POSIX mode bits on Windows.
}
