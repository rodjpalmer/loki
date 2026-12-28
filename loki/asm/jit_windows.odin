#+build windows
package loki_asm

import "core:mem"
import win32 "core:sys/windows"

@(private)
platform_jit_alloc :: proc(code: []u8) -> (Jit_Buf, string) {
	sz := win32.SIZE_T(len(code))
	ptr := win32.VirtualAlloc(nil, sz, win32.MEM_COMMIT | win32.MEM_RESERVE, win32.PAGE_READWRITE)
	if ptr == nil do return {}, "VirtualAlloc failed"

	mem.copy(ptr, raw_data(code), len(code))

	old_prot: win32.DWORD
	if !win32.VirtualProtect(ptr, sz, win32.PAGE_EXECUTE_READ, &old_prot) {
		_ = win32.VirtualFree(ptr, 0, win32.MEM_RELEASE)
		return {}, "VirtualProtect(PAGE_EXECUTE_READ) failed"
	}
	return Jit_Buf{ptr = ptr, size = len(code)}, ""
}

@(private)
platform_jit_free :: proc(buf: Jit_Buf) {
	if buf.ptr != nil {
		_ = win32.VirtualFree(buf.ptr, 0, win32.MEM_RELEASE)
	}
}
